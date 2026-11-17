import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/services/reminder_scheduler.dart';
import 'package:gaamtachi/store/app_store.dart';

void main() {
  late DateTime clock;
  late RecordingReminderScheduler rec;

  AppStore make({bool schedule = true}) {
    clock = DateTime(2026, 10, 23, 21, 30);
    rec = RecordingReminderScheduler();
    final s = AppStore(seedDemo: false, start: clock, clock: () => clock, reminders: rec);
    if (schedule) {
      s.drafts
        ..['pills'] = '20'
        ..['testReminder'] = '1';
      s.startEvent();
    }
    return s;
  }

  List<ReminderPlan> checks() => rec.last.where((r) => r.kind == ReminderKind.checkIn).toList();

  test('off by default: nothing is scheduled', () async {
    final s = make();
    await s.flush();
    expect(s.checkInAt, isNull);
    expect(checks(), isEmpty);
  });

  test('turning it on schedules one message tomorrow at 10:00', () async {
    final s = make();
    s.setSetting('checkIn', true);
    await s.flush();
    expect(s.checkInAt, DateTime(2026, 10, 24, 10));
    expect(checks(), hasLength(1));
    expect(checks().single.at, DateTime(2026, 10, 24, 10));
  });

  test('the message says nothing about health', () async {
    final s = make();
    s.setSetting('checkIn', true);
    await s.flush();
    final m = checks().single;
    final text = '${m.title} ${m.body}'.toLowerCase();
    for (final w in ['hiv', 'prep', 'pill', 'dose', 'clinic', 'help']) {
      expect(text.contains(w), isFalse, reason: w);
    }
  });

  test('turning it off cancels it', () async {
    final s = make();
    s.setSetting('checkIn', true);
    s.setSetting('checkIn', false);
    await s.flush();
    expect(checks(), isEmpty);
    expect(s.checkInAt, isNull);
  });

  test('works with no schedule and when paused', () async {
    final s = make(schedule: false);
    s.setSetting('checkIn', true);
    await s.flush();
    expect(checks(), hasLength(1));
  });

  test('after it is due the switch goes back off, once', () async {
    final s = make();
    s.setSetting('checkIn', true);
    clock = DateTime(2026, 10, 24, 10, 5);
    s.onClockTick();
    await s.flush();
    expect(s.p.settings['checkIn'], false);
    expect(checks(), isEmpty);
    final n = s.log.length;
    s.onClockTick();
    expect(s.log.length, n);
  });

  test('the log holds only the switch, no reason or text', () async {
    final s = make();
    s.setSetting('checkIn', true);
    final e = s.log.last;
    expect(e.type, EventType.settingChanged);
    expect(e.payload, {'key': 'checkIn', 'value': true});
  });
}
