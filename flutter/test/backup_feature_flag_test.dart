import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/backup_wiring.dart';
import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/services/background_backup.dart';
import 'package:gaamtachi/store/app_store.dart';

import 'support/backup_support.dart';

void main() {
  test(
    'disabled backup preserves local history and existing cloud files',
    () async {
      final cloud = InMemoryBackupProvider();
      cloud.files['existing-backup'] = [1, 2, 3];
      final cloudBefore = Map<String, List<int>>.from(cloud.files);
      final phone = Phone(cloud);
      await phone.log('existing-local-event');
      final background = RecordingBackgroundBackup();
      final store = AppStore(
        repo: phone.repo,
        backup: phone.service,
        backupChoices: const [BackupProviderKind.drive],
        background: background,
        seedDemo: false,
      );

      expect(kBackupEnabled, isFalse);
      expect(store.backupAvailable, isFalse);
      expect(store.backup, isNull);
      expect(store.backupChoices, isEmpty);
      cloud.failWith = Exception('provider must not be accessed');

      store.register();
      store.setConsent('backup', true);
      await store.flush();
      await store.syncBackup();
      expect(
        await store.enableBackup(BackupProviderKind.drive),
        contains('not available'),
      );
      expect(
        await store.restoreFromBackup(BackupProviderKind.drive, 'unused-key'),
        contains('not available'),
      );
      expect(await store.backupKeyText(), isNull);
      expect(await store.backupProvider(), isNull);
      expect(cloud.failWith, isA<Exception>());
      expect(cloud.files, cloudBefore);
      expect(
        (await phone.repo.loadAll()).any(
          (event) => event.id == 'existing-local-event',
        ),
        isTrue,
      );
      expect(background.calls, isEmpty);

      var opened = 0;
      expect(
        await runBackupTask(() async {
          opened++;
          return phone.service;
        }),
        BackupTaskOutcome.skipped,
      );
      expect(opened, 0);
      await expectLater(
        openBackupProvider(BackupProviderKind.drive, interactive: true),
        throwsA(isA<StateError>()),
      );
      store.dispose();
    },
    skip: kBackupEnabled,
  );

  test(
    'enabled backup retains the existing native provider behavior',
    () async {
      final phone = Phone(InMemoryBackupProvider());
      final store = AppStore(
        repo: phone.repo,
        backup: phone.service,
        backupChoices: const [BackupProviderKind.drive],
        seedDemo: false,
      );

      expect(store.backupAvailable, isTrue);
      store.register();
      await store.flush();
      expect(await store.enableBackup(BackupProviderKind.drive), isNull);
      expect(store.backupIsOn, isTrue);
      expect(phone.cloud.files, isNotEmpty);
      store.dispose();
    },
    skip: !kBackupEnabled,
  );
}
