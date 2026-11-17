import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/backup/backup_crypto.dart';
import 'package:gaamtachi/data/backup/backup_key.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/data/backup/backup_service.dart';

import 'support/backup_support.dart';

Future<String> keyOf(Phone p) async => (await p.service.keyText())!;

/// A cloud whose next folder listing can be out of date, like a real one a moment after
/// another phone wrote.
class StaleOnceProvider extends InMemoryBackupProvider {
  List<String>? stale;
  @override
  Future<List<String>> list() async {
    final s = stale;
    if (s != null) {
      stale = null;
      return s;
    }
    return super.list();
  }
}

void main() {
  const drive = BackupProviderKind.drive;

  group('enable', () {
    test('uploads the history; the cloud holds ciphertext only', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('e1', 1);
      await a.log('e2', 2);
      expect(await a.service.enable(drive), BackupEnable.ok);
      expect(await a.service.isEnabled(), isTrue);
      final names = cloud.files.keys.toList()..sort();
      expect(names, [BackupCrypto.markerName, 'chunk-000000.bin']);
      final all = cloud.files.values.expand((b) => b).toList();
      final text = String.fromCharCodes(all);
      expect(text.contains('secret-note'), isFalse);
      expect(text.contains('doseTaken'), isFalse);
    });

    test('a key is made on the phone and shown as grouped text', () async {
      final a = Phone(InMemoryBackupProvider());
      expect(await a.service.keyText(), isNull);
      await a.service.enable(drive);
      final t = await a.service.keyText();
      expect(BackupKeyCodec.decode(t!), await a.keys.read());
      expect(await a.service.keySaved(), isFalse);
      await a.service.markKeySaved();
      expect(await a.service.keySaved(), isTrue);
    });

    test('an existing backup is not overwritten; the person is told to restore', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('e1');
      await a.service.enable(drive);
      final b = Phone(cloud);
      expect(await b.service.enable(drive), BackupEnable.alreadyExists);
      expect(await b.service.isEnabled(), isFalse);
      expect(await b.keys.read(), isNull);
    });

    test('a sign-in that was refused or a network failure changes nothing', () async {
      final cloud = InMemoryBackupProvider();
      final denied = Phone(cloud);
      final auth = BackupService(
        repo: denied.repo,
        providerFor: (k, {required interactive}) async => throw const BackupAuthLost('no'),
        store: denied.store,
        keys: denied.keys,
      );
      expect(await auth.enable(drive), BackupEnable.authNeeded);
      expect(await denied.keys.read(), isNull);

      final down = Phone(cloud);
      cloud.failWith = Exception('offline');
      expect(await down.service.enable(drive), BackupEnable.offline);
      expect(await down.keys.read(), isNull);
      expect(await down.store.readProvider(), isNull);
    });
  });

  group('restore', () {
    test('a new phone gets every event with the key', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud, chunkSize: 2);
      for (var i = 0; i < 5; i++) {
        await a.log('e$i', i);
      }
      await a.service.enable(drive);
      final b = Phone(cloud);
      expect(await b.service.restore(drive, await keyOf(a)), BackupRestore.ok);
      expect(await b.ids(), await a.ids());
      expect(await b.service.isEnabled(), isTrue);
      expect(await b.service.keySaved(), isTrue); // they typed it
    });

    test('a wrong key leaves the phone exactly as it was', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('e1');
      await a.service.enable(drive);
      final b = Phone(cloud);
      final other = BackupKeyCodec.encode(BackupCrypto.newKey());
      expect(await b.service.restore(drive, other), BackupRestore.wrongKey);
      expect(await b.ids(), isEmpty);
      expect(await b.keys.read(), isNull);
      expect(await b.store.readProvider(), isNull);
      // and the marker still names the first phone
      expect((await a.service.sync()).ok, isTrue);
    });

    test('a mistyped key is refused before the cloud is touched', () async {
      final cloud = InMemoryBackupProvider();
      var asked = 0;
      final b = Phone(cloud);
      final svc = BackupService(
        repo: b.repo,
        providerFor: (k, {required interactive}) async {
          asked++;
          return cloud;
        },
        store: b.store,
        keys: b.keys,
      );
      expect(await svc.restore(drive, 'ABCD-EFGH'), BackupRestore.badKey);
      expect(asked, 0);
    });

    test('no backup in the account', () async {
      final b = Phone(InMemoryBackupProvider());
      expect(await b.service.restore(drive, BackupKeyCodec.encode(BackupCrypto.newKey())), BackupRestore.noBackup);
    });

    test('offline and refused permission are reported and change nothing', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('e1');
      await a.service.enable(drive);
      final key = await keyOf(a);
      final b = Phone(cloud);
      cloud.failWith = Exception('offline');
      expect(await b.service.restore(drive, key), BackupRestore.offline);
      cloud.failWith = const BackupAuthLost('revoked');
      expect(await b.service.restore(drive, key), BackupRestore.authNeeded);
      expect(await b.keys.read(), isNull);
    });

    test('a chunk that was changed or dropped is detected', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud, chunkSize: 1);
      for (var i = 0; i < 3; i++) {
        await a.log('e$i', i);
      }
      await a.service.enable(drive);
      final key = await keyOf(a);

      final tampered = InMemoryBackupProvider()..files.addAll({for (final e in cloud.files.entries) e.key: List<int>.of(e.value)});
      tampered.files['chunk-000001.bin']![5] ^= 1;
      expect(await Phone(tampered).service.restore(drive, key), BackupRestore.corrupt);

      final swapped = InMemoryBackupProvider()..files.addAll({for (final e in cloud.files.entries) e.key: List<int>.of(e.value)});
      final t = swapped.files['chunk-000001.bin']!;
      swapped.files['chunk-000001.bin'] = swapped.files['chunk-000002.bin']!;
      swapped.files['chunk-000002.bin'] = t;
      expect(await Phone(swapped).service.restore(drive, key), BackupRestore.corrupt);

      final dropped = InMemoryBackupProvider()..files.addAll({for (final e in cloud.files.entries) e.key: List<int>.of(e.value)});
      dropped.files.remove('chunk-000001.bin');
      final p = Phone(dropped);
      // a hole in the chain is not accepted as a whole history, and the phone stays as it was
      expect(await p.service.restore(drive, key), BackupRestore.corrupt);
      expect(await p.keys.read(), isNull);
    });
  });

  group('sync between phones', () {
    test('two phones converge on the union', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('a1', 1);
      await a.service.enable(drive);
      final b = Phone(cloud);
      await b.service.restore(drive, await keyOf(a));
      await b.log('b1', 2);
      expect((await b.service.sync()).pushed, 1);
      await a.log('a2', 3);
      final r = await a.service.useThisPhone(); // takes the marker, then pulls b1 and pushes a2
      expect(r.ok, isTrue);
      expect(r.pulled, 1);
      expect(r.pushed, 1);
      expect(await a.ids(), ['a1', 'a2', 'b1']);
      await b.service.useThisPhone();
      expect(await b.ids(), ['a1', 'a2', 'b1']);
    });

    test('two writers for the same chunk: the loser pulls and retries', () async {
      final cloud = StaleOnceProvider();
      final a = Phone(cloud);
      await a.log('a1', 1);
      await a.service.enable(drive);
      final b = Phone(cloud);
      await b.service.restore(drive, await keyOf(a));
      // a writes chunk 1 while b still believes the folder holds only chunk 0
      await a.log('a2', 2);
      await a.service.useThisPhone();
      await b.log('b2', 3);
      cloud.stale = ['chunk-000000.bin', BackupCrypto.markerName];
      final r = await b.service.useThisPhone(); // its first look is stale: the write is refused, then it retries
      expect(r.ok, isTrue);
      expect(r.pulled, 1);
      expect(await b.ids(), ['a1', 'a2', 'b2']);
      await a.service.useThisPhone();
      expect(await a.ids(), ['a1', 'a2', 'b2']);
      expect(cloud.files.keys.where((n) => BackupCrypto.chunkIndex(n) != null), hasLength(3));
    });

    test('a sign-in that lapsed is reported and nothing is lost', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.service.enable(drive);
      await a.log('a1');
      final lapsed = BackupService(
        repo: a.repo,
        providerFor: (k, {required interactive}) async => throw const BackupAuthLost('expired'),
        store: a.store,
        keys: a.keys,
      );
      final r = await lapsed.sync();
      expect(r.error, isA<BackupAuthLost>());
      expect(r.ok, isFalse);
      expect((await a.service.sync()).pushed, 1); // later, signed in again: it goes up
    });

    test('a network failure during sync is an error, not a crash', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.service.enable(drive);
      await a.log('a1');
      cloud.failWith = Exception('offline');
      expect((await a.service.sync()).ok, isFalse);
      expect((await a.service.sync()).ok, isTrue);
    });

    test('sync with backup off does nothing', () async {
      final a = Phone(InMemoryBackupProvider());
      final r = await a.service.sync();
      expect(r.ok, isFalse);
      expect(r.pushed, 0);
    });
  });

  group('one active phone (cooperative)', () {
    test('restoring on a new phone makes it the active one; the old phone is told, not erased', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('a1', 1);
      await a.service.enable(drive);
      final b = Phone(cloud);
      await b.service.restore(drive, await keyOf(a));

      await a.log('a2', 2);
      final r = await a.service.sync();
      expect(r.error, isA<BackupDisplaced>());
      expect(await a.service.wasDisplaced(), isTrue);
      expect(await a.ids(), ['a1', 'a2']); // nothing erased
      expect(cloud.files.length, 2); // marker + chunk 0, a2 was not pushed
      expect(await a.keys.read(), isNotNull);
    });

    test('the active phone is not displaced by its own sync', () async {
      final a = Phone(InMemoryBackupProvider());
      await a.service.enable(drive);
      for (var i = 0; i < 3; i++) {
        await a.log('e$i', i);
        expect((await a.service.sync()).ok, isTrue);
      }
      expect(await a.service.wasDisplaced(), isFalse);
    });

    test('"Use this phone" takes it back, and the other phone is then the displaced one', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('a1', 1);
      await a.service.enable(drive);
      final b = Phone(cloud);
      await b.service.restore(drive, await keyOf(a));
      await a.log('a2', 2);
      expect((await a.service.sync()).error, isA<BackupDisplaced>());

      final back = await a.service.useThisPhone();
      expect(back.ok, isTrue);
      expect(await a.service.wasDisplaced(), isFalse);
      expect(back.pushed, 1);
      expect((await b.service.sync()).error, isA<BackupDisplaced>());
    });

    test('a displaced phone may still make its last upload, and it merges', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('a1', 1);
      await a.service.enable(drive);
      final b = Phone(cloud);
      await b.service.restore(drive, await keyOf(a));
      await a.log('a2', 2);
      expect(await a.service.finalUpload(), FinalUpload.done);
      await b.service.sync();
      expect(await b.ids(), ['a1', 'a2']);
    });

    test('final upload: nothing new, nothing to do; no key, nothing to do; wrong key, refused', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      expect(await a.service.finalUpload(), FinalUpload.nothingToDo);
      await a.service.enable(drive);
      expect(await a.service.finalUpload(), FinalUpload.nothingToDo);
      await a.log('a1');
      await a.service.sync();
      // a phone whose key does not match the cloud copy is refused, not retried
      final c = Phone(cloud);
      await c.keys.write(BackupCrypto.newKey());
      await c.store.writeProvider(drive);
      expect(await c.service.finalUpload(), FinalUpload.refused);
    });

    test('final upload offline says so', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.service.enable(drive);
      await a.log('a1');
      cloud.failWith = Exception('offline');
      expect(await a.service.finalUpload(), FinalUpload.offline);
      expect(await a.service.finalUpload(), FinalUpload.done);
    });
  });

  group('delete and forget', () {
    test('deleting removes every file from the cloud and the key from the phone', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('a1');
      await a.service.enable(drive);
      await a.service.deleteBackup();
      expect(cloud.files, isEmpty);
      expect(await a.keys.read(), isNull);
      expect(await a.service.isEnabled(), isFalse);
      expect(await a.ids(), ['a1']); // local data stays
    });

    test('a delete that cannot reach the cloud throws and keeps the key', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.service.enable(drive);
      cloud.failWith = Exception('offline');
      await expectLater(a.service.deleteBackup(), throwsException);
      expect(await a.keys.read(), isNotNull);
    });

    test('forgetting on this phone leaves the cloud copy and it can be restored later', () async {
      final cloud = InMemoryBackupProvider();
      final a = Phone(cloud);
      await a.log('a1');
      await a.service.enable(drive);
      final key = await keyOf(a);
      await a.service.forgetLocal();
      expect(await a.keys.read(), isNull);
      expect(cloud.files, isNotEmpty);
      final again = Phone(cloud);
      expect(await again.service.restore(drive, key), BackupRestore.ok);
      expect(await again.ids(), ['a1']);
    });
  });
}
