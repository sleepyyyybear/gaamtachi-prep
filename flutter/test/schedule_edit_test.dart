import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/home_state.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/domain/setup_validation.dart';
import 'package:gaamtachi/store/app_store.dart';

AppStore realStore() => AppStore(seedDemo: false, start: DateTime(2026, 10, 23, 20, 5));

void main() {
  group('My PrEP text', () {
    test('daily', () {
      final s = AppStore(); // prototype: daily at 8:00 pm, "my blue one", 9 pills
      expect(s.scheduleTitle, 'Daily pill · 8:00 pm');
      expect(s.scheduleDetail, 'my blue one · 9 pills left');
    });

    test('injection and 2-1-1', () {
      final s = realStore();
      s.drafts
        ..['lastInj'] = '2026-09-01'
        ..['nextInj'] = '2026-11-01';
      s.startInjection();
      expect(s.scheduleTitle, 'Injection · next visit Nov 1');
      expect(s.scheduleDetail, 'Reminder before the visit is on');

      final e = realStore();
      e.drafts['pills'] = '12';
      e.startEvent();
      expect(e.scheduleTitle, 'Pills around sex (2-1-1)');
      expect(e.scheduleDetail, '12 pills left');
    });

    test('no schedule', () {
      expect(realStore().scheduleTitle, 'No schedule yet');
    });
  });

  group('edit a daily schedule', () {
    test('the form opens filled in', () {
      final s = AppStore();
      expect(s.beginEdit(), R.editPill);
      expect(s.drafts['time'], '20:00');
      expect(s.drafts['pills'], '9');
      expect(s.drafts['nickname'], 'my blue one');
    });

    test('the same checks as set-up', () {
      final s = AppStore();
      s.beginEdit();
      expect(s.editPillError(), isNull);
      s.drafts['pills'] = '';
      expect(s.editPillError(), isNotNull);
      s.drafts['pills'] = '20';
      s.drafts['time'] = '99:00';
      expect(s.editPillError(), isNotNull);
    });

    test('saving changes the details but never the streak, journey or status', () {
      final s = AppStore();
      final streak = s.p.streak;
      final together = s.p.together;
      final presence = s.p.lastPresenceAt;
      s.beginEdit();
      s.drafts
        ..['time'] = '07:30'
        ..['pills'] = '28'
        ..['nickname'] = '  morning pill '
        ..['color'] = 'Pink';
      s.saveEdit();
      expect(s.p.doseHour, 7);
      expect(s.p.doseMinute, 30);
      expect(s.p.pillsLeft, 28);
      expect(s.p.pillNickname, 'morning pill');
      expect(s.p.pillColor, 'Pink');
      expect(s.p.scheduleStatus, ScheduleStatus.active);
      expect(s.p.streak, streak);
      expect(s.p.together, together);
      expect(s.p.lastPresenceAt, presence); // an edit is not a dose
      expect(s.drafts.containsKey('time'), isFalse);
    });

    test('a new time starts from the next dose: the earlier slot is not late', () {
      final s = AppStore(); // 8:05 pm, today's 8:00 pm dose not logged yet
      s.beginEdit();
      s.drafts['time'] = '07:30';
      s.saveEdit();
      expect(s.homeState, HomeState.doseDue);
      expect(s.doseStatus, 'Upcoming');
      expect(s.p.streak, 12);
    });

    test('changing the time cannot hide a dose that was already missed', () {
      var t = DateTime(2026, 10, 23, 20, 5);
      final s = AppStore(clock: () => t);
      t = DateTime(2026, 10, 24, 9, 0); // 13 hours after the 8:00 pm slot, no tick yet
      s.beginEdit();
      s.drafts['time'] = '22:00';
      s.saveEdit();
      expect(s.p.missedSlots, contains(Projection.day(DateTime(2026, 10, 23, 20))));
      expect(s.p.streak, 0);
      expect(s.p.together, 48); // the journey never resets
    });

    test('an edit while paused keeps it paused', () {
      final s = AppStore();
      s.pauseSchedule();
      s.beginEdit();
      s.drafts['pills'] = '40';
      s.saveEdit();
      expect(s.p.scheduleStatus, ScheduleStatus.paused);
      expect(s.p.pillsLeft, 40);
    });

    test('clearing the nickname and shape works', () {
      final s = AppStore();
      s.beginEdit();
      s.drafts['nickname'] = '   ';
      s.saveEdit();
      expect(s.p.pillNickname, '');
    });
  });

  group('edit an injection or 2-1-1 schedule', () {
    test('injection: next visit and reminder switch', () {
      final s = realStore();
      s.drafts
        ..['lastInj'] = '2026-09-01'
        ..['nextInj'] = '2026-11-01';
      s.startInjection();
      expect(s.beginEdit(), R.editInjection);
      expect(s.drafts['nextInj'], '2026-11-01');
      expect(s.drafts['remindVisit'], '1');
      s.drafts
        ..['nextInj'] = '2026-12-10'
        ..['remindVisit'] = '0';
      expect(s.editInjectionError(), isNull);
      s.saveEdit();
      expect(s.p.nextInjection, DateTime(2026, 12, 10));
      expect(s.p.remindVisit, isFalse);
      expect(s.p.regimen, Regimen.injection);
    });

    test('injection: a past or missing date is refused', () {
      final s = realStore();
      s.drafts['nextInj'] = '2026-10-01';
      s.startInjection();
      s.beginEdit();
      s.drafts['nextInj'] = '2026-10-01';
      expect(s.editInjectionError(), isNotNull);
      s.drafts.remove('nextInj');
      expect(s.editInjectionError(), isNotNull);
      expect(SetupValidator.nextVisit('2026-10-23', DateTime(2026, 10, 23, 20)), isNull);
    });

    test('2-1-1: pills and the test reminder', () {
      final s = realStore();
      s.drafts['pills'] = '12';
      s.startEvent();
      expect(s.beginEdit(), R.editEvent);
      expect(s.drafts['pills'], '12');
      expect(s.drafts['testReminder'], '1');
      s.drafts
        ..['pills'] = '20'
        ..['testReminder'] = '0';
      expect(s.editEventError(), isNull);
      s.saveEdit();
      expect(s.p.pillsLeft, 20);
      expect(s.p.testReminder, isFalse);
      s.drafts['pills'] = '0';
      expect(s.editEventError(), isNotNull);
    });
  });

  test('the edit is one event and replays the same way', () {
    final s = AppStore();
    s.beginEdit();
    s.drafts
      ..['time'] = '06:15'
      ..['pills'] = '33';
    s.saveEdit();
    final replayed = Projection.replay(s.log, engine: s.engine, game: s.game);
    expect(replayed.doseHour, 6);
    expect(replayed.doseMinute, 15);
    expect(replayed.pillsLeft, 33);
  });
}
