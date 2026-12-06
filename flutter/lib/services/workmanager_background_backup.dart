import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../app/backup_wiring.dart';
import 'background_backup.dart';

// Phone only (Android and iOS). The browser build never imports this file.

/// The real one, using the `workmanager` package (Android WorkManager, iOS BGTaskScheduler).
/// All package calls are in this class. They were written from the package's documentation
/// and not compiled: if a name differs in the version you get, change it here.
class WorkmanagerBackgroundBackup implements BackgroundBackup {
  const WorkmanagerBackgroundBackup();

  @override
  // isInDebugMode removed in workmanager 0.10 — use WorkmanagerDebug handlers instead.
  Future<void> init() => kBackupEnabled
      ? Workmanager().initialize(backupCallbackDispatcher)
      : Future<void>.value();

  @override
  Future<void> schedule() => !kBackupEnabled
      ? Future<void>.value()
      : Workmanager().registerPeriodicTask(
          kBackupTaskName,
          kBackupTaskName,
          frequency: const Duration(hours: 24),
          // Not right away: a first run at a random-looking time, so uploads do not line up
          // with when the person last used the app.
          initialDelay: const Duration(hours: 6),
          constraints: Constraints(
            networkType: NetworkType.connected,
            requiresBatteryNotLow: true,
          ),
          // v0.10: registerPeriodicTask uses ExistingPeriodicWorkPolicy, not ExistingWorkPolicy.
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
          backoffPolicy: BackoffPolicy.exponential,
          backoffPolicyDelay: const Duration(minutes: 15),
        );

  @override
  Future<void> cancel() => kBackupEnabled
      ? Workmanager().cancelByUniqueName(kBackupTaskName)
      : Future<void>.value();
}

/// Runs in its own isolate when the system wakes the app for the job.
@pragma('vm:entry-point')
void backupCallbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    final outcome = await runBackupTask(openBackupService);
    // false asks the system to try again later (only for a failure that may pass).
    return outcome != BackupTaskOutcome.failed;
  });
}
