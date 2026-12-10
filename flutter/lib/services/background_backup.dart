import '../app/backup_flags.dart';
import '../data/backup/backup_provider.dart';
import '../data/backup/backup_service.dart';
import '../domain/events.dart';

/// Name of the repeating job. Also listed in the iOS settings (platform/apply.py).
const String kBackupTaskName = 'gaamtachi.backup';

/// Asks the phone to run the backup now and then, even when the app is closed.
///
/// What this is and is not: Android runs the job about once a day when there is a network
/// and the battery is not low. iOS runs it when the system decides to (it may be rarely, or
/// not at all). So the backup that happens while the app is open (see `AppStore`) stays the
/// main one, and this only catches the days the app was not opened.
abstract class BackgroundBackup {
  Future<void> init();

  /// Make sure the repeating job exists. Safe to call again.
  Future<void> schedule();

  /// Remove the repeating job (backup turned off, logged out, account deleted).
  Future<void> cancel();
}

class NoopBackgroundBackup implements BackgroundBackup {
  const NoopBackgroundBackup();
  @override
  Future<void> init() async {}
  @override
  Future<void> schedule() async {}
  @override
  Future<void> cancel() async {}
}

/// For tests: writes down what it was asked to do.
class RecordingBackgroundBackup implements BackgroundBackup {
  final List<String> calls = [];
  @override
  Future<void> init() async => calls.add('init');
  @override
  Future<void> schedule() async => calls.add('schedule');
  @override
  Future<void> cancel() async => calls.add('cancel');
}

enum BackupTaskOutcome { skipped, done, failed }

/// Whether the person's own choices still allow a backup, read from the log: backup was
/// agreed to (and not withdrawn), and not switched off in settings.
bool backupAllowed(List<AppEvent> log) {
  if (log.isEmpty) return false;
  bool? consent;
  var switchedOff = false;
  final sorted = List<AppEvent>.of(log)..sort(compareEvents);
  for (final e in sorted) {
    if (e.type == EventType.consentChanged &&
        e.get<String>('scope') == 'backup') {
      consent = e.get<bool>('value') ?? false;
    }
    if (e.type == EventType.settingChanged &&
        e.get<String>('key') == 'backupOn') {
      switchedOff = e.payload['value'] == false;
    }
  }
  return consent == true && !switchedOff;
}

/// One run of the job. Does nothing unless backup is set up on this phone AND the log says
/// the person still wants it. Never throws.
Future<BackupTaskOutcome> runBackupTask(
  Future<BackupService> Function() open,
) async {
  if (!kBackupEnabled) {
    return BackupTaskOutcome.skipped;
  }
  try {
    final service = await open();
    if (!await service.isEnabled()) return BackupTaskOutcome.skipped;
    if (!backupAllowed(await service.repo.loadAll())) {
      return BackupTaskOutcome.skipped;
    }
    final r = await service.sync();
    if (r.error is BackupDisplaced) {
      return BackupTaskOutcome.skipped; // the app shows a notice when it opens
    }
    if (r.error is BackupAuthLost) {
      return BackupTaskOutcome
          .skipped; // needs a person; the app says so when it opens
    }
    return r.ok ? BackupTaskOutcome.done : BackupTaskOutcome.failed;
  } catch (_) {
    return BackupTaskOutcome.failed;
  }
}
