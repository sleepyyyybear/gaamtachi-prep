import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/services/reminder_scheduler.dart';
import 'package:gaamtachi/store/app_store.dart';

void main() {
  const planner = ReminderPlanner(ClinicalConfig());
  final now = DateTime(2026, 10, 23, 18); // before the 20:00 dose

  Projection daily({int pills = 30}) => Projection()
    ..regimen = Regimen.daily
    ..scheduleStatus = ScheduleStatus.active
    ..pillsLeft = pills;

  group('planner', () {
    test('daily: one reminder per day plus nudges for the first two days', () {
      final plans = planner.plan(daily(), now);
      final doses = plans.where((r) => r.kind == ReminderKind.dose).toList();
      final nudges = plans.where((r) => r.kind == ReminderKind.doseFollowUp).toList();
      expect(doses.length, 8); // today + 7 days
      expect(nudges.length, 2);
      expect(doses.first.at, DateTime(2026, 10, 23, 20));
      expect(nudges.first.at, DateTime(2026, 10, 23, 21));
    });

    test('logged slot drops that day only', () {
      final p = daily()..loggedSlots.add(Projection.day(DateTime(2026, 10, 23, 20)));
      final plans = planner.plan(p, now);
      expect(plans.first.at, DateTime(2026, 10, 24, 20));
      expect(plans.where((r) => r.at.day == 23), isEmpty);
    });

    test('past due time today gives a nudge only if still ahead', () {
      final late = DateTime(2026, 10, 23, 21, 30);
      final plans = planner.plan(daily(), late);
      expect(plans.where((r) => r.at.day == 23), isEmpty);
    });

    test('wording is neutral by default and user wording is cleaned', () {
      expect(planner.plan(daily(), now).first.title, kDefaultReminderText);
      expect(ReminderPlanner.cleanWording('  Water\n the   plants  '), 'Water the plants');
      expect(ReminderPlanner.cleanWording('   '), kDefaultReminderText);
      expect(ReminderPlanner.cleanWording('x' * 200).length, kMaxReminderText);
      for (final r in planner.plan(daily(pills: 5), now)) {
        final t = '${r.title} ${r.body}'.toLowerCase();
        expect(t.contains('prep'), isFalse);
        expect(t.contains('hiv'), isFalse);
        expect(t.contains('pill'), isFalse);
      }
    });

    test('ids are unique and fit in 32 bits', () {
      final plans = planner.plan(daily(pills: 5), now);
      expect(plans.map((r) => r.id).toSet().length, plans.length);
      expect(plans.every((r) => r.id < 2147483647), isTrue);
    });

    test('nothing when paused, stopped, none, event-driven, or switched off', () {
      for (final st in [ScheduleStatus.paused, ScheduleStatus.stopped, ScheduleStatus.none]) {
        expect(planner.plan(daily()..scheduleStatus = st, now), isEmpty);
      }
      expect(planner.plan(daily()..regimen = Regimen.event211, now), isEmpty);
      expect(planner.plan(daily(), now, enabled: false), isEmpty);
    });

    test('away for days: daily reminder stays, extra nudges stop', () {
      final p = daily()..lastPresenceAt = now.subtract(const Duration(days: 4));
      final plans = planner.plan(p, now);
      expect(plans.where((r) => r.kind == ReminderKind.doseFollowUp), isEmpty);
      expect(plans.where((r) => r.kind == ReminderKind.dose), isNotEmpty);
    });

    test('supply reminder only when running low', () {
      expect(planner.plan(daily(pills: 30), now).any((r) => r.kind == ReminderKind.supply), isFalse);
      final low = planner.plan(daily(pills: 5), now).where((r) => r.kind == ReminderKind.supply).toList();
      expect(low.length, 1);
      expect(low.single.at, DateTime(2026, 10, 24, 10));
      expect(low.single.title, kSupplyReminderText);
    });

    test('injection: day before and day of, morning', () {
      final p = Projection()
        ..regimen = Regimen.injection
        ..scheduleStatus = ScheduleStatus.active
        ..nextInjection = DateTime(2026, 10, 30, 14);
      final plans = planner.plan(p, now);
      expect(plans.map((r) => r.at).toList(),
          [DateTime(2026, 10, 29, 9), DateTime(2026, 10, 30, 9)]);
    });

    test('list is capped', () {
      const tight = ReminderPlanner(ClinicalConfig(), horizonDays: 60, maxPending: 10);
      expect(tight.plan(daily(), now).length, 10);
    });
  });

  group('store drives the scheduler', () {
    test('logging today drops today and keeps the rest', () async {
      final rec = RecordingReminderScheduler();
      final s = AppStore(reminders: rec); // demo clock 20:05, seeded daily at 20:00
      await s.flush();
      final before = rec.last;
      expect(before, isNotEmpty);
      s.logDose();
      await s.flush();
      expect(rec.last.where((r) => r.at.isBefore(DateTime(2026, 10, 24))), isEmpty);
    });

    test('turning reminders off cancels everything', () async {
      final rec = RecordingReminderScheduler();
      final s = AppStore(reminders: rec);
      s.setSetting('remindersHere', false);
      await s.flush();
      expect(rec.last, isEmpty);
    });

    test('custom wording flows through', () async {
      final rec = RecordingReminderScheduler();
      final s = AppStore(reminders: rec);
      s.drafts['reminderText'] = 'Water the plants';
      s.saveReminderText();
      await s.flush();
      expect(rec.last.first.title, 'Water the plants');
    });

    test('pausing cancels, resuming restores', () async {
      final rec = RecordingReminderScheduler();
      final s = AppStore(reminders: rec);
      s.pauseSchedule();
      await s.flush();
      expect(rec.last, isEmpty);
      s.resumeSchedule();
      await s.flush();
      expect(rec.last, isNotEmpty);
    });
  });
}
