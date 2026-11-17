import 'reminder_planner.dart';

/// Schedules local notifications. Nothing leaves the phone.
abstract class ReminderScheduler {
  /// Prepare the plugin and channels. Safe to call more than once.
  Future<void> init();

  /// Ask the OS for permission. Returns whether notifications are allowed.
  /// Call this from the setup flow, after we explain why, not at app start.
  Future<bool> requestPermission();

  /// Replace everything scheduled with [plans]. An empty list cancels all.
  Future<void> sync(List<ReminderPlan> plans);
}

class NoopReminderScheduler implements ReminderScheduler {
  const NoopReminderScheduler();
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<void> sync(List<ReminderPlan> plans) async {}
}

/// For tests: remembers the last plan it was given.
class RecordingReminderScheduler implements ReminderScheduler {
  List<ReminderPlan> last = const [];
  int syncCount = 0;
  @override
  Future<void> init() async {}
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> sync(List<ReminderPlan> plans) async {
    last = List<ReminderPlan>.of(plans);
    syncCount++;
  }
}
