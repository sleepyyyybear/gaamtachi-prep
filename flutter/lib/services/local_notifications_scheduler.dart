import 'dart:io' show Platform;

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'reminder_planner.dart';
import 'reminder_scheduler.dart';

/// flutter_local_notifications implementation.
///
/// Platform setup that lives outside Dart is applied by `platform/apply.py`
/// (README "Feature 14"):
///  - Android: POST_NOTIFICATIONS permission, RECEIVE_BOOT_COMPLETED, the plugin's
///    boot and scheduled-notification receivers, core-library desugaring, and a
///    plain status-bar icon (`ic_stat_notify`) so the launcher icon is not shown.
///  - iOS: the AppDelegate sets the plugin as the notification centre delegate.
class LocalNotificationsScheduler implements ReminderScheduler {
  LocalNotificationsScheduler({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _ready = false;
  List<ReminderPlan>? _applied;

  // Neutral channel name, shown in system settings.
  static const String _channelId = 'daily';
  static const String _channelName = 'Reminders';

  @override
  Future<void> init() async {
    if (_ready) return;
    try {
      tzdata.initializeTimeZones();
      await _refreshZone();
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      // v23: initialize() is now all-named-parameters.
      await _plugin.initialize(settings: settings);
      _ready = true;
    } catch (_) {
      _ready = true;
    }
  }

  Future<void> _refreshZone() async {
    try {
      final tzInfo = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(tzInfo.identifier));
    } catch (_) {
      // Keep the previous zone. Wall-clock reminders may be off until next sync.
    }
  }

  @override
  Future<bool> requestPermission() async {
    await init();
    if (Platform.isAndroid) {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestNotificationsPermission() ?? false;
    }
    if (Platform.isIOS) {
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      return await ios?.requestPermissions(alert: true, badge: false, sound: true) ?? false;
    }
    return false;
  }

  @override
  Future<void> sync(List<ReminderPlan> plans) async {
    await init();
    await _refreshZone();
    if (_applied != null && _sameList(_applied!, plans)) return; // nothing changed
    await _plugin.cancelAll();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
      iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true, presentBadge: false),
    );
    for (final r in plans) {
      // v23: zonedSchedule() is now all-named-parameters;
      // uiLocalNotificationDateInterpretation removed (iOS now always uses absolute time).
      await _plugin.zonedSchedule(
        id: r.id,
        title: r.title,
        body: r.body.isEmpty ? null : r.body,
        scheduledDate: tz.TZDateTime.from(r.at, tz.local),
        notificationDetails: details,
        // Inexact: no exact-alarm permission needed. A few minutes of drift is fine.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    _applied = List<ReminderPlan>.of(plans);
  }

  static bool _sameList(List<ReminderPlan> a, List<ReminderPlan> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
