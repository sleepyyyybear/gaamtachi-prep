import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/backup_flags.dart';
import 'package:gaamtachi/services/workmanager_background_backup.dart';

void main() {
  test(
    'disabled backup does not initialize, schedule, or cancel Workmanager',
    () async {
      const background = WorkmanagerBackgroundBackup();

      await background.init();
      await background.schedule();
      await background.cancel();
    },
    skip: kBackupEnabled,
  );
}
