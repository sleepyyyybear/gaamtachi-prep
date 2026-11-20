// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

/// Start 2-1-1
class PlanStartScreen extends StatelessWidget {
  const PlanStartScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Start 2-1-1',
      children: [
        WH('When is it?'),
        WRadio('Tonight', selected: true),
        WRadio('Tomorrow', selected: false),
        WRadio('Later this week', selected: false),
        WCard(children: [WS('Your doses'), WRow('2 pills', sub: '2 to 24 hours before'), WRow('1 pill', sub: '24 hours after the first two'), WRow('1 pill', sub: '48 hours after the first two')]),
        WNote('Reminders use neutral wording. [Wording for clinician review]', tone: 'review'),
        WBtn('Start my plan', to: R.mission, primary: true, act: (c) { StoreScope.of(c).planMission(); return null; }),
      ],
    );
  }
}

/// 2-1-1 mission
class MissionScreen extends StatelessWidget {
  const MissionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: '2-1-1 mission',
      dark: true,
      help: true,
      bottom: [
        WBtn('Another exposure? Log it', to: R.logExposure),
        WBtn('Something off plan? Get advice', to: R.help),
        WProto('Prototype: this step is late', to: R.missionLate),
        WS('If you miss a step, I won\'t guess. I\'ll point you to a clinic.'),
      ],
      children: [
        WPet(label: 'Gaâmtachi with you', size: 90, mood: WPetMood.calm),
        WH('Your 2-1-1 mission'),
        WMissionSteps(),
        WBtn('I took it', to: null, primary: true, act: (c) => StoreScope.of(c).missionTake()),
      ],
    );
  }
}

/// Log an exposure
class LogExposureScreen extends StatelessWidget {
  const LogExposureScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Log an exposure',
      children: [
        WH('Log an exposure'),
        WField('When did it happen?', hint: 'Today, [TIME]', obscure: false, lines: 1),
        WP('Did you take 2 pills, 2 to 24 hours before?'),
        WBtn('Yes', to: R.mission, primary: true, act: (c) => StoreScope.of(c).logExposure(true)),
        WBtn('No', to: R.help, act: (c) => StoreScope.of(c).logExposure(false)),
        WBtn('I\'m not sure', to: R.help, act: (c) => StoreScope.of(c).logExposure(false)),
        WNote('Open item: this screen must also catch a pre-dose under 2 hours before and an exposure logged before any pre-dose.', tone: 'warn'),
        WNote('Wording for clinician review.', tone: 'review'),
      ],
    );
  }
}

/// 2-1-1: step is late
class MissionLateScreen extends StatelessWidget {
  const MissionLateScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: '2-1-1: step is late',
      dark: true,
      help: true,
      children: [
        WPet(label: 'Gaâmtachi with you', size: 100, mood: WPetMood.calm),
        WH('This step is late'),
        WP('Thanks for telling me. What happened?'),
        WBtn('I took it, but late', to: R.missionOffPlan, act: (c) { StoreScope.of(c).missionLate(); return null; }),
        WBtn('I haven\'t taken it yet', to: R.missionOffPlan, act: (c) { StoreScope.of(c).missionLate(); return null; }),
        WBtn('I skipped it', to: R.missionOffPlan, act: (c) { StoreScope.of(c).missionLate(); return null; }),
      ],
    );
  }
}

/// 2-1-1: off plan, check with a clinic
class MissionOffPlanScreen extends StatelessWidget {
  const MissionOffPlanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: '2-1-1: off plan, check with a clinic',
      dark: true,
      children: [
        WPet(label: 'Gaâmtachi caring', size: 100, mood: WPetMood.calm),
        WH('Let\'s check with a clinic'),
        WP('I can\'t tell whether you\'re still protected. Your mission is on hold, not lost.'),
        WNote('PEP works best within 72 hours. [Wording for clinician review]', tone: 'review'),
        WBtn('Find my clinic', to: R.clinicList, primary: true),
        WBtn(tr('Call the hotline {hotlineNumber}', {'hotlineNumber': s.hotlineNumber}), to: null, act: (c) { StoreScope.of(c).callHotline(); return kStay; }),
        WLink('Back to Home', to: R.homeEvent),
      ],
    );
  }
}

/// 2-1-1: mission complete
class MissionCompleteScreen extends StatelessWidget {
  const MissionCompleteScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: '2-1-1: mission complete',
      nav: 0,
      children: [
        WPet(label: 'Gaâmtachi celebrating', size: 140, mood: WPetMood.happy),
        WH('Mission complete!'),
        WCard(tone: 'warn', children: [WS('Coins found'), WH(tr('+{rewardCoins}', {'rewardCoins': s.rewardCoins})), WBar('This month\'s limit', s.missionUsed / 60, trail: tr('{missionUsed} of 60', {'missionUsed': s.missionUsed})), WS('The limit exists so the app never pays for more exposure.')]),
        WBtn('Back to Home', to: R.homeEvent, primary: true),
        WLink('Gaâmtachi\'s room', to: R.petRoom),
      ],
    );
  }
}
