import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/clinical_engine.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/domain/setup_validation.dart';
import 'package:gaamtachi/store/app_store.dart';

final now = DateTime(2026, 10, 23, 20, 5);

AppStore store({bool withSchedule = true, bool reminder = true}) {
  final s = AppStore(seedDemo: false, start: now);
  if (withSchedule) {
    s.drafts
      ..['pills'] = '12'
      ..['testReminder'] = reminder ? '1' : '0';
    s.startEvent();
  }
  return s;
}

void main() {
  group('validator', () {
    test('needs a real date, not in the future, within a year', () {
      expect(SetupValidator.testDate(null, now), isNotNull);
      expect(SetupValidator.testDate('2026-02-31', now), isNotNull);
      expect(SetupValidator.testDate('2026-10-24', now), isNotNull);
      expect(SetupValidator.testDate('2025-10-22', now), isNotNull);
      expect(SetupValidator.testDate('2025-10-23', now), isNull);
      expect(SetupValidator.testDate('2026-10-23', now), isNull);
      expect(SetupValidator.testDate('2026-09-01', now), isNull);
    });
  });

  group('store', () {
    test('the form opens on today with the reminder switch as it is', () {
      final s = store(reminder: true);
      expect(s.beginLogTest(), R.logTest);
      expect(s.drafts['testDate'], '2026-10-23');
      expect(s.drafts['testReminder'], '1');
      final off = store(reminder: false)..beginLogTest();
      expect(off.drafts['testReminder'], '0');
    });

    test('a test today restarts the clock', () {
      final s = store();
      expect(s.lastTestText, 'none logged yet');
      s.beginLogTest();
      s.saveTest();
      expect(s.p.lastTestAt, now);
      expect(s.lastTestText, 'Oct 23');
      expect(s.nextTestReminder, DateTime(2027, 1, 21)); // 90 days on
      expect(s.testSavedMessage, 'Saved. Next reminder around Jan 21.');
    });

    test('an earlier day is dated to that day', () {
      final s = store();
      s.beginLogTest();
      s.drafts['testDate'] = '2026-10-13';
      s.saveTest();
      expect(s.p.lastTestAt, DateTime(2026, 10, 13, 12));
      expect(s.nextTestReminder, DateTime(2027, 1, 11));
    });

    test('logging an older test later never moves the clock back', () {
      final s = store();
      s.beginLogTest();
      s.saveTest(); // today
      s.beginLogTest();
      s.drafts['testDate'] = '2026-08-01';
      s.saveTest();
      expect(s.p.lastTestAt, now);
    });

    test('a bad date changes nothing', () {
      final s = store();
      final before = s.log.length;
      s.beginLogTest();
      s.drafts['testDate'] = '2026-12-25';
      expect(s.logTestError(), isNotNull);
      s.saveTest();
      expect(s.log.length, before);
      expect(s.p.lastTestAt, isNull);
    });

    test('turning the reminder off is saved with the test', () {
      final s = store(reminder: true);
      s.beginLogTest();
      s.drafts['testReminder'] = '0';
      s.saveTest();
      expect(s.p.testReminder, isFalse);
      expect(s.nextTestReminder, isNull);
      expect(s.testSavedMessage, 'Saved');
    });

    test('turning it on is saved too', () {
      final s = store(reminder: false);
      s.beginLogTest();
      s.drafts['testReminder'] = '1';
      s.saveTest();
      expect(s.p.testReminder, isTrue);
      expect(s.nextTestReminder, isNotNull);
    });

    test('no result is asked for or kept', () {
      final s = store();
      s.beginLogTest();
      s.saveTest();
      final e = s.log.firstWhere((e) => e.type == EventType.hivTestDone);
      expect(e.payload.keys.toSet(), {'date'});
    });

    test('works with no schedule yet, without touching one', () {
      final s = store(withSchedule: false);
      s.beginLogTest();
      s.saveTest();
      expect(s.p.lastTestAt, now);
      expect(s.log.where((e) => e.type == EventType.scheduleEdited), isEmpty);
    });

    test('streak, coins and journey are untouched', () {
      final s = store();
      final streak = s.streak, coins = s.coins, together = s.together;
      s.beginLogTest();
      s.saveTest();
      expect((s.streak, s.coins, s.together), (streak, coins, together));
    });

    test('replaying the log gives the same result', () {
      final s = store();
      s.beginLogTest();
      s.drafts['testDate'] = '2026-10-13';
      s.saveTest();
      final again = Projection.replay(s.log,
          engine: const ClinicalEngine(ClinicalConfig()), game: s.game);
      expect(again.lastTestAt, s.p.lastTestAt);
    });
  });
}
