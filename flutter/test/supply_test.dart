import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/clinical_engine.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/domain/setup_validation.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/services/reminder_scheduler.dart';
import 'package:gaamtachi/store/app_store.dart';

AppStore dailyStore({int pills = 30, ReminderScheduler? reminders}) {
  final s = AppStore(
    seedDemo: false,
    start: DateTime(2026, 10, 23, 20, 5),
    reminders: reminders ?? const NoopReminderScheduler(),
  );
  s.drafts
    ..['time'] = '20:00'
    ..['pills'] = '$pills';
  s.startDaily();
  return s;
}

void main() {
  group('validator', () {
    test('needs a whole number of at least 1', () {
      for (final v in [null, '', 'abc', '0', '-3', '2.5']) {
        expect(SetupValidator.morePills(v, 10), isNotNull, reason: '$v');
      }
      expect(SetupValidator.morePills('30', 10), isNull);
      expect(SetupValidator.morePills(' 30 ', 10), isNull);
    });

    test('the total cannot pass the limit', () {
      expect(SetupValidator.morePills('${SetupValidator.maxPills}', 0), isNull);
      expect(SetupValidator.morePills('${SetupValidator.maxPills + 1}', 0), isNotNull);
      expect(SetupValidator.morePills('10', SetupValidator.maxPills - 5), isNotNull);
      expect(SetupValidator.morePills('5', SetupValidator.maxPills - 5), isNull);
    });
  });

  group('store', () {
    test('adds to what is left and logs one event', () {
      final s = dailyStore(pills: 5);
      final before = s.log.length;
      expect(s.beginAddPills(), R.addPills);
      s.drafts['addPills'] = '30';
      expect(s.addPillsError(), isNull);
      s.addPills();
      expect(s.pillsLeft, 35);
      expect(s.log.length, before + 1);
      expect(s.log.last.payload['added'], 30);
      expect(s.drafts['addPills'], isNull);
    });

    test('a bad number changes nothing', () {
      final s = dailyStore(pills: 5);
      final before = s.log.length;
      s.beginAddPills();
      s.drafts['addPills'] = '0';
      expect(s.addPillsError(), isNotNull);
      s.addPills();
      expect(s.pillsLeft, 5);
      expect(s.log.length, before);
    });

    test('the form always opens empty', () {
      final s = dailyStore();
      s.drafts['addPills'] = '12';
      s.beginAddPills();
      expect(s.drafts['addPills'], isNull);
    });

    test('doses count down from the new total', () {
      final s = dailyStore(pills: 3);
      s.drafts['addPills'] = '10';
      s.addPills();
      s.logDose();
      expect(s.pillsLeft, 12);
    });

    test('replaying the log gives the same count', () {
      final s = dailyStore(pills: 4);
      s.logDose(); // 3
      s.drafts['addPills'] = '20';
      s.addPills(); // 23
      s.advanceToNext(20, 0);
      s.logDose(); // 22
      final again = Projection.replay(s.log,
          engine: const ClinicalEngine(ClinicalConfig()), game: s.game);
      expect(again.pillsLeft, s.pillsLeft);
      expect(again.pillsLeft, 22);
    });

    test('an old-style absolute update still works', () {
      final s = dailyStore(pills: 4);
      final p = Projection.replay([
        ...s.log,
        AppEvent(
          id: 'z',
          type: EventType.supplyUpdated,
          tag: EventTag.clinical,
          occurredAt: s.now,
          recordedAt: s.now,
          payload: const {'pills': 50},
        ),
      ], engine: const ClinicalEngine(ClinicalConfig()), game: s.game);
      expect(p.pillsLeft, 50);
    });

    test('the low-supply reminder goes away once there are enough pills', () async {
      final rec = RecordingReminderScheduler();
      final s = dailyStore(pills: 3, reminders: rec);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.last.any((r) => r.kind == ReminderKind.supply), isTrue);
      s.drafts['addPills'] = '30';
      s.addPills();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.last.any((r) => r.kind == ReminderKind.supply), isFalse);
    });
  });
}
