import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/clinical_engine.dart';
import 'package:gaamtachi/domain/home_state.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/store/app_store.dart';

void main() {
  group('clinical engine', () {
    const engine = ClinicalEngine(ClinicalConfig());
    final due = DateTime(2026, 10, 23, 20);

    test('classifies a dose by how late it is', () {
      expect(engine.classify(due, due.add(const Duration(hours: 1))), DoseOutcome.onTime);
      expect(engine.classify(due, due.add(const Duration(hours: 5))), DoseOutcome.mildlyLate);
      expect(engine.classify(due, due.add(const Duration(hours: 10))), DoseOutcome.moderatelyLate);
      expect(engine.classify(due, due.add(const Duration(hours: 13))), DoseOutcome.veryLate);
    });

    test('pet waits, never leaves', () {
      expect(engine.petMood(const Duration(minutes: 30)), PetMood.happy);
      expect(engine.petMood(const Duration(hours: 2)), PetMood.anxious);
      expect(engine.petMood(const Duration(hours: 5)), PetMood.waiting);
    });

    test('pre-dose window for 2-1-1', () {
      final exposure = DateTime(2026, 10, 23, 22);
      expect(engine.preDoseInWindow(exposure.subtract(const Duration(hours: 3)), exposure), isTrue);
      expect(engine.preDoseInWindow(exposure.subtract(const Duration(minutes: 30)), exposure), isFalse);
    });
  });

  group('store and projection (demo seed)', () {
    test('seed replays to the demo numbers', () {
      final s = AppStore();
      expect(s.streak, 12);
      expect(s.together, 48);
      expect(s.pillsLeft, 9);
      expect(s.homeState, HomeState.doseDue);
    });

    test('on time dose: streak and coins grow, second log in the same slot is ignored', () {
      final s = AppStore();
      final coins = s.coins;
      expect(s.logDose(), R.taken);
      expect(s.streak, 13);
      expect(s.together, 49);
      expect(s.coins, coins + 10);
      s.logDose();
      expect(s.together, 49);
    });

    test('late then missed: streak breaks, journey and coins stay', () {
      final s = AppStore();
      final coins = s.coins;
      s.advance(const Duration(hours: 5));
      expect(s.homeState, HomeState.waiting);
      s.advanceToNext(8, 30);
      expect(s.homeState, HomeState.dayMissed);
      expect(s.streak, 0);
      expect(s.together, 48);
      expect(s.coins, coins); // nothing was taken away
      expect(s.logDose(), R.takenLate); // a late log still counts
      expect(s.streak, 1);
      expect(s.together, 49);
    });

    test('several days away shows the gentle check-in', () {
      final s = AppStore();
      s.advance(const Duration(days: 4));
      expect(s.homeState, HomeState.away);
    });

    test('honest skip earns a little and breaks the streak like a miss', () {
      final s = AppStore();
      final coins = s.coins;
      s.skipDose('forgot');
      expect(s.streak, 0);
      expect(s.coins, coins + 2);
    });

    test('pause keeps streak and journey, resume brings the dose card back', () {
      final s = AppStore();
      s.pauseSchedule();
      expect(s.homeState, HomeState.paused);
      s.advance(const Duration(days: 10));
      expect(s.streak, 12);
      s.resumeSchedule();
      expect(s.homeState, isNot(HomeState.paused));
      expect(s.together, 48);
    });

    test('coins never go negative and unaffordable items are refused', () {
      final s = AppStore();
      s.selectItem('Gold crown', 99999);
      expect(s.buySelected(), isFalse);
      expect(s.coins, greaterThanOrEqualTo(0));
      s.selectItem('Scarf', 30);
      final before = s.coins;
      expect(s.buySelected(), isTrue);
      expect(s.coins, before - 30);
    });

    test('red-flag text goes to the help card', () {
      final s = AppStore();
      expect(s.sendPet('the condom broke last night'), R.help);
      expect(s.sendPet('what if I am late'), kStay);
    });

    test('2-1-1 mission completes with the monthly cap applied', () {
      final s = AppStore();
      s.startEvent();
      s.planMission();
      s.missionTake(); // pre-dose
      expect(s.logExposure(true), R.mission);
      s.missionTake(); // follow-up 1
      final coins = s.coins;
      expect(s.missionTake(), R.missionComplete); // follow-up 2
      expect(s.coins, coins + 20);
    });

    test('exposure without a valid pre-dose puts the mission on hold', () {
      final s = AppStore();
      s.startEvent();
      s.planMission();
      s.missionTake();
      expect(s.logExposure(false), R.help);
      expect(s.p.mission.status, MissionStatus.onHold);
    });

    test('log is append-only and replays to the same state', () {
      final s = AppStore();
      s.logDose();
      final again = Projection.replay(s.log, engine: s.engine, game: s.game);
      expect(again.coins, s.coins);
      expect(again.streak, s.streak);
    });
  });
}
