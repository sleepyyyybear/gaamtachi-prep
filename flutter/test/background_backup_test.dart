import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/backup_flags.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/background_backup.dart';
import 'package:gaamtachi/store/app_store.dart';

import 'support/backup_support.dart';

const drive = BackupProviderKind.drive;

AppEvent consent(String id, int minute, bool value) {
  final t = DateTime(2026, 10, 23, 20, minute);
  return AppEvent(
    id: id,
    type: EventType.consentChanged,
    tag: defaultTag(EventType.consentChanged),
    occurredAt: t,
    recordedAt: t,
    payload: {'scope': 'backup', 'value': value},
  );
}

AppEvent setting(String id, int minute, String key, Object? value) {
  final t = DateTime(2026, 10, 23, 20, minute);
  return AppEvent(
    id: id,
    type: EventType.settingChanged,
    tag: defaultTag(EventType.settingChanged),
    occurredAt: t,
    recordedAt: t,
    payload: {'key': key, 'value': value},
  );
}

void main() {
  group('backupAllowed', () {
    test('empty log: no', () => expect(backupAllowed([]), isFalse));
    test(
      'agreed: yes',
      () => expect(backupAllowed([consent('a', 1, true)]), isTrue),
    );
    test('agreed then withdrawn: no', () {
      expect(
        backupAllowed([consent('a', 1, true), consent('b', 2, false)]),
        isFalse,
      );
    });
    test('withdrawn then agreed again: yes', () {
      expect(
        backupAllowed([consent('a', 1, false), consent('b', 2, true)]),
        isTrue,
      );
    });
    test('switched off in settings: no, and back on: yes', () {
      final base = [consent('a', 1, true), setting('b', 2, 'backupOn', false)];
      expect(backupAllowed(base), isFalse);
      expect(
        backupAllowed([...base, setting('c', 3, 'backupOn', true)]),
        isTrue,
      );
    });
    test('order in the list does not matter', () {
      expect(
        backupAllowed([consent('b', 2, false), consent('a', 1, true)]),
        isFalse,
      );
    });
  });

  group('runBackupTask', () {
    test('skipped when backup was never set up on this phone', () async {
      final p = Phone(InMemoryBackupProvider());
      await p.repo.append(consent('a', 1, true));
      expect(
        await runBackupTask(() async => p.service),
        BackupTaskOutcome.skipped,
      );
    });

    test(
      'skipped when the person has withdrawn consent, nothing uploaded',
      () async {
        final srv = InMemoryBackupProvider();
        final p = Phone(srv);
        await p.repo.append(consent('a', 1, true));
        await p.service.enable(drive);
        final before = srv.files.length;
        await p.repo.append(consent('b', 2, false));
        expect(
          await runBackupTask(() async => p.service),
          BackupTaskOutcome.skipped,
        );
        expect(srv.files.length, before);
      },
    );

    test('done: uploads what is new', () async {
      final srv = InMemoryBackupProvider();
      final p = Phone(srv);
      await p.repo.append(consent('a', 1, true));
      await p.service.enable(drive);
      await p.repo.append(setting('b', 2, 'x', 1));
      final before = srv.files.length;
      expect(
        await runBackupTask(() async => p.service),
        BackupTaskOutcome.done,
      );
      expect(srv.files.length, greaterThan(before));
    });

    test(
      'skipped, not failed, when another phone is the active one or sign-in lapsed',
      () async {
        final cloud = InMemoryBackupProvider();
        final a = Phone(cloud);
        await a.repo.append(consent('a', 1, true));
        await a.service.enable(drive);
        final b = Phone(cloud);
        await b.service.restore(drive, (await a.service.keyText())!);
        expect(
          await runBackupTask(() async => a.service),
          BackupTaskOutcome.skipped,
        ); // displaced
        cloud.failWith = const BackupAuthLost('expired');
        expect(
          await runBackupTask(() async => b.service),
          BackupTaskOutcome.skipped,
        ); // needs a person, the app says so
      },
    );

    test('failed (not thrown) when opening or syncing breaks', () async {
      expect(
        await runBackupTask(() async => throw Exception('db locked')),
        BackupTaskOutcome.failed,
      );
    });
  }, skip: !kBackupEnabled);

  test('a disabled build exits before opening a backup service', () async {
    var opens = 0;
    final outcome = await runBackupTask(() async {
      opens++;
      return Phone(InMemoryBackupProvider()).service;
    });

    expect(outcome, BackupTaskOutcome.skipped);
    expect(opens, 0);
  }, skip: kBackupEnabled);

  group('store keeps the background job in step', () {
    AppStore make(Phone p, RecordingBackgroundBackup rec) => AppStore(
      repo: p.repo,
      backup: p.service,
      background: rec,
      seedDemo: false,
    );

    test(
      'scheduled once when backup is on, cancelled when switched off',
      () async {
        final p = Phone(InMemoryBackupProvider());
        final rec = RecordingBackgroundBackup();
        final s = make(p, rec);
        s.setConsent('backup', true);
        await s.flush();
        s.setSetting('x', 1); // unrelated change: no second call
        await s.flush();
        expect(rec.calls, ['schedule']);
        s.setSetting('backupOn', false);
        await s.flush();
        expect(rec.calls, ['schedule', 'cancel']);
        s.dispose();
      },
    );

    test('never scheduled without consent', () async {
      final p = Phone(InMemoryBackupProvider());
      final rec = RecordingBackgroundBackup();
      final s = make(p, rec);
      s.setSetting('x', 1);
      await s.flush();
      expect(rec.calls, isNot(contains('schedule')));
      s.dispose();
    });
  }, skip: !kBackupEnabled);
}
