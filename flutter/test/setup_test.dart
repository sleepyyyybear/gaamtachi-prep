import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/home_state.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/domain/setup_validation.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/reminder_planner.dart';
import 'package:gaamtachi/services/reminder_scheduler.dart';
import 'package:gaamtachi/store/app_store.dart';

AppStore realStore({DateTime? start, ReminderScheduler? reminders}) {
  final store = AppStore(
    seedDemo: false,
    start: start ?? DateTime(2026, 10, 23, 20, 5),
    reminders: reminders ?? const NoopReminderScheduler(),
  );
  store.setLanguage(AppLang.en);
  return store;
}

void main() {
  L10n.lang = AppLang.en;
  final now = DateTime(2026, 10, 23, 20, 5);

  group('validators', () {
    test('alias', () {
      expect(SetupValidator.alias('Minh'), isNull);
      expect(SetupValidator.alias('  '), isNotNull);
      expect(SetupValidator.alias(null), isNotNull);
      expect(SetupValidator.alias('x' * 41), isNotNull);
      expect(SetupValidator.alias('a\u0007b'), isNotNull);
    });

    test('pills', () {
      expect(SetupValidator.pills('30'), isNull);
      expect(SetupValidator.pills(' 7 '), isNull);
      expect(SetupValidator.pills(''), isNotNull);
      expect(SetupValidator.pills('0'), isNotNull);
      expect(SetupValidator.pills('abc'), isNotNull);
      expect(SetupValidator.pills('366'), isNotNull);
    });

    test('time of day', () {
      expect(SetupValidator.parseHm('20:00'), (20, 0));
      expect(SetupValidator.parseHm('7:05'), (7, 5));
      expect(SetupValidator.parseHm('24:00'), isNull);
      expect(SetupValidator.parseHm('12:60'), isNull);
      expect(SetupValidator.parseHm('8 pm'), isNull);
      expect(SetupValidator.time(null), isNotNull);
    });

    test('dates', () {
      expect(SetupValidator.parseDate('2026-11-01'), DateTime(2026, 11, 1));
      expect(SetupValidator.parseDate('2026-02-31'), isNull);
      expect(SetupValidator.parseDate('01/11/2026'), isNull);
    });

    test('injection dates', () {
      expect(
        SetupValidator.injectionDates('2026-09-01', '2026-11-01', now),
        isNull,
      );
      expect(SetupValidator.injectionDates(null, '2026-11-01', now), isNotNull);
      expect(SetupValidator.injectionDates('2026-09-01', null, now), isNotNull);
      expect(
        SetupValidator.injectionDates('2026-11-05', '2026-12-01', now),
        contains('future'),
      );
      expect(
        SetupValidator.injectionDates('2026-09-01', '2026-10-01', now),
        contains('past'),
      );
      expect(
        SetupValidator.injectionDates('2026-10-20', '2026-10-20', now),
        contains('after'),
      );
      expect(
        SetupValidator.injectionDates('2026-09-01', '2028-01-01', now),
        contains('year'),
      );
      expect(
        SetupValidator.injectionDates('2026-09-01', '2026-10-23', now),
        isNull,
      ); // visit today is fine
    });

    test('confirmation box', () {
      expect(SetupValidator.confirmed('1'), isNull);
      expect(SetupValidator.confirmed('0'), isNotNull);
      expect(SetupValidator.confirmed(null), isNotNull);
    });
  });

  group('store forms', () {
    test('get started asks for nothing and records the start', () {
      final s = realStore();
      s.register();
      expect(
        s.log.where((e) => e.type == EventType.accountCreated),
        hasLength(1),
      );
      expect(
        s.log.map((e) => e.payload.toString()).join(),
        isNot(contains('password')),
      );
    });

    test(
      'daily set-up: values land in the schedule and the form is cleared',
      () {
        final s = realStore();
        s.drafts
          ..['time'] = '07:30'
          ..['pills'] = '28'
          ..['nickname'] = '  my blue one '
          ..['color'] = 'Blue';
        expect(s.dailyError(), isNull);
        s.startDaily();
        expect(s.p.regimen, Regimen.daily);
        expect(s.p.doseHour, 7);
        expect(s.p.doseMinute, 30);
        expect(s.p.pillsLeft, 28);
        expect(s.p.pillNickname, 'my blue one');
        expect(s.drafts.containsKey('time'), isFalse);
        expect(s.drafts.containsKey('pills'), isFalse);
      },
    );

    test(
      'daily set-up refuses a missing or odd pill count and a long nickname',
      () {
        final s = realStore();
        expect(s.dailyError(), isNotNull); // pills empty
        s.drafts['pills'] = '30';
        expect(s.dailyError(), isNull); // time defaults to 20:00
        s.drafts['time'] = '25:00';
        expect(s.dailyError(), isNotNull);
        s.drafts['time'] = '20:00';
        s.drafts['nickname'] = 'x' * 31;
        expect(s.dailyError(), isNotNull);
      },
    );

    test('injection set-up uses the chosen dates and the reminder switch', () {
      final s = realStore();
      s.drafts
        ..['lastInj'] = '2026-09-01'
        ..['nextInj'] = '2026-11-01'
        ..['remindVisit'] = '0';
      expect(s.injectionError(), isNull);
      s.startInjection();
      expect(s.p.regimen, Regimen.injection);
      expect(s.p.nextInjection, DateTime(2026, 11, 1));
      expect(s.p.remindVisit, isFalse);
      const planner = ReminderPlanner(ClinicalConfig());
      expect(planner.plan(s.p, now), isEmpty);
    });

    test('after "I had my injection" the next visit is one interval away', () {
      final s = realStore();
      s.injectionDone();
      expect(s.p.nextInjection, DateTime(2026, 12, 22)); // 60 days after Oct 23
    });

    test('2-1-1 needs the confirmation and a pill count', () {
      final s = realStore();
      expect(s.eventError(), isNotNull);
      s.drafts['confirmMsm'] = '1';
      expect(s.eventError(), isNotNull); // pills missing
      s.drafts['pills'] = '12';
      expect(s.eventError(), isNull);
      s.startEvent();
      expect(s.p.regimen, Regimen.event211);
      expect(s.p.pillsLeft, 12);
      expect(s.p.testReminder, isTrue);
    });

    test('the Prototype buttons only exist in the prototype', () {
      expect(AppStore().prototype, isTrue);
      expect(realStore().prototype, isFalse);
    });

    test(
      'reminder permission is asked in the real app and the answer is saved',
      () async {
        final rec = RecordingReminderScheduler();
        final s = realStore(reminders: rec);
        expect(await s.requestReminderPermission(), isTrue);
        expect(s.p.settings['notifPermission'], isTrue);
        final demo = AppStore(reminders: rec);
        expect(await demo.requestReminderPermission(), isFalse);
        expect(demo.p.settings.containsKey('notifPermission'), isFalse);
      },
    );
  });

  group('first day', () {
    test('a new person sees the first-day home', () {
      expect(realStore().homeState, HomeState.firstDay);
    });

    test('setting up an 8:00 am dose at 8:05 pm is not "missed"', () {
      final s = realStore();
      s.drafts
        ..['time'] = '08:00'
        ..['pills'] = '30';
      s.startDaily();
      expect(s.homeState, HomeState.doseDue);
      expect(s.doseStatus, 'Upcoming');
      s.advance(
        const Duration(hours: 2),
      ); // 22:05, still the same pre-start slot
      expect(s.homeState, HomeState.doseDue);
      expect(s.p.missedSlots, isEmpty);
    });

    test('the first real slot after set-up behaves normally', () {
      final s = realStore();
      s.drafts
        ..['time'] = '08:00'
        ..['pills'] = '30';
      s.startDaily();
      s.advanceToNext(8, 0);
      s.advance(const Duration(hours: 5)); // 13:00, five hours late
      expect(s.homeState, HomeState.waiting);
      s.advance(const Duration(hours: 9)); // 22:00, 14 hours late
      expect(s.homeState, HomeState.dayMissed);
    });
  });

  group('HIV test reminder (2-1-1)', () {
    const planner = ReminderPlanner(ClinicalConfig());
    Projection event({DateTime? lastTest}) => Projection()
      ..regimen = Regimen.event211
      ..scheduleStatus = ScheduleStatus.active
      ..testReminder = true
      ..scheduleStartedAt = DateTime(2026, 10, 1, 9)
      ..lastTestAt = lastTest;

    test('nothing yet, scheduled once it is within two weeks', () {
      expect(planner.plan(event(), DateTime(2026, 10, 23, 12)), isEmpty);
      final plans = planner.plan(event(), DateTime(2026, 12, 20, 12));
      expect(plans.single.at, DateTime(2026, 12, 30, 10));
      expect(plans.single.kind, ReminderKind.testCheck);
      expect(plans.single.title, kTestReminderText);
    });

    test('overdue repeats daily for two weeks, then stops', () {
      final soon = planner.plan(event(), DateTime(2027, 1, 5, 12));
      expect(soon.single.at, DateTime(2027, 1, 6, 10));
      expect(planner.plan(event(), DateTime(2027, 1, 20, 12)), isEmpty);
    });

    test('a logged test restarts the clock', () {
      expect(
        planner.plan(
          event(lastTest: DateTime(2027, 1, 10)),
          DateTime(2027, 1, 20, 12),
        ),
        isEmpty,
      );
      final s = AppStore();
      s.logHivTest();
      expect(s.p.lastTestAt, isNotNull);
    });

    test('switched off means silent', () {
      final p = event()..testReminder = false;
      expect(planner.plan(p, DateTime(2026, 12, 20, 12)), isEmpty);
    });
  });
}
