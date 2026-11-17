import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/backup/backup_crypto.dart';
import 'package:gaamtachi/data/backup/backup_key.dart';

void main() {
  group('BackupKeyCodec', () {
    test('a key survives the round trip', () {
      for (var i = 0; i < 50; i++) {
        final key = BackupCrypto.newKey();
        expect(BackupKeyCodec.decode(BackupKeyCodec.encode(key)), key);
      }
    });

    test('the text is 14 groups of 4 and uses only the safe alphabet', () {
      final t = BackupKeyCodec.encode(List<int>.generate(32, (i) => i * 7));
      final groups = t.split('-');
      expect(groups, hasLength(14));
      expect(groups.every((g) => g.length == 4), isTrue);
      expect(RegExp(r'^[0-9A-HJKMNP-TV-Z-]+$').hasMatch(t), isTrue); // no I, L, O, U
    });

    test('an all-zero key is 52 zeros then a checksum', () {
      final key = List<int>.filled(32, 0);
      final t = BackupKeyCodec.encode(key);
      expect(t.replaceAll('-', '').substring(0, 52), '0' * 52);
      expect(BackupKeyCodec.decode(t), key);
    });

    test('case, spaces, missing dashes and look-alike letters are forgiven', () {
      final key = BackupCrypto.newKey();
      final t = BackupKeyCodec.encode(key);
      expect(BackupKeyCodec.decode(t.toLowerCase()), key);
      expect(BackupKeyCodec.decode(t.replaceAll('-', ' ')), key);
      expect(BackupKeyCodec.decode(t.replaceAll('-', '')), key);
      expect(BackupKeyCodec.decode('  $t\n'), key);
      // 0 may be typed as O, 1 as I or L
      final slip = t.replaceAll('0', 'O').replaceAll('1', 'I');
      expect(BackupKeyCodec.decode(slip), key);
    });

    test('one wrong character is caught by the checksum', () {
      final key = List<int>.generate(32, (i) => (i * 5 + 3) & 0xff); // fixed, so the test cannot flake
      final t = BackupKeyCodec.encode(key).replaceAll('-', '');
      var caught = 0;
      for (var i = 0; i < t.length; i++) {
        final c = t[i];
        const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
        final other = alphabet[(alphabet.indexOf(c) + 1) % 32];
        final bad = t.substring(0, i) + other + t.substring(i + 1);
        if (BackupKeyCodec.decode(bad) == null) caught++;
      }
      expect(caught, t.length); // every single-character change is refused
    });

    test('wrong length, foreign characters and empty text are refused', () {
      final t = BackupKeyCodec.encode(BackupCrypto.newKey());
      expect(BackupKeyCodec.decode(''), isNull);
      expect(BackupKeyCodec.decode(t.substring(0, t.length - 1)), isNull);
      expect(BackupKeyCodec.decode('$t-A'), isNull);
      expect(BackupKeyCodec.decode(t.replaceFirst(t[0], 'U')), isNull);
      expect(BackupKeyCodec.decode('!!!!'), isNull);
    });

    test('encode insists on 32 bytes', () {
      expect(() => BackupKeyCodec.encode([1, 2, 3]), throwsArgumentError);
    });
  });

  group('BackupCrypto', () {
    const crypto = BackupCrypto();

    test('seal and open round trip; the place in the chain is bound', () async {
      final key = BackupCrypto.newKey();
      final env = await crypto.seal(key, [1, 2, 3], 'prev', 4);
      expect(await crypto.open(key, env, 'prev', 4), [1, 2, 3]);
      await expectLater(crypto.open(key, env, 'other', 4), throwsA(isA<BackupCorrupt>()));
      await expectLater(crypto.open(key, env, 'prev', 5), throwsA(isA<BackupCorrupt>()));
    });

    test('a wrong key and an altered chunk are refused', () async {
      final key = BackupCrypto.newKey();
      final env = await crypto.seal(key, [9, 9], '', 0);
      await expectLater(crypto.open(BackupCrypto.newKey(), env, '', 0), throwsA(isA<BackupCorrupt>()));
      final bad = List<int>.of(env)..[env.length - 1] ^= 1;
      await expectLater(crypto.open(key, bad, '', 0), throwsA(isA<BackupCorrupt>()));
      await expectLater(crypto.open(key, [1, 2, 3], '', 0), throwsA(isA<BackupCorrupt>()));
    });

    test('padding hides small size differences', () {
      final a = BackupCrypto.encode([{'a': 1}]);
      final b = BackupCrypto.encode([{'a': 1, 'b': 'x' * 40}]);
      expect(a.length % 1024, 0);
      expect(a.length, b.length);
    });

    test('chunk names sort in chain order and parse back', () {
      expect(BackupCrypto.chunkName(7), 'chunk-000007.bin');
      expect(BackupCrypto.chunkIndex('chunk-000007.bin'), 7);
      expect(BackupCrypto.chunkIndex('active.bin'), isNull);
      expect(BackupCrypto.chunkIndex('chunk-7.bin'), isNull);
      final names = [for (final i in [10, 2, 1, 100]) BackupCrypto.chunkName(i)]..sort();
      expect(names.map(BackupCrypto.chunkIndex), [1, 2, 10, 100]);
    });

    test('the marker opens only with the right key', () async {
      final key = BackupCrypto.newKey();
      final m = await crypto.sealMarker(key, 'phone-a');
      expect(await crypto.openMarker(key, m), 'phone-a');
      await expectLater(crypto.openMarker(BackupCrypto.newKey(), m), throwsA(isA<BackupCorrupt>()));
    });

    test('newKey makes 32 different random bytes each time', () {
      final a = BackupCrypto.newKey();
      expect(a, hasLength(32));
      expect(BackupCrypto.newKey(), isNot(a));
    });
  });
}
