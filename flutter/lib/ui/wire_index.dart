import 'package:material_ui/material_ui.dart';

import '../app/routes.dart';
import 'kit.dart';

/// Lists every screen so reviewers can jump to any of them.
class WireIndexScreen extends StatelessWidget {
  const WireIndexScreen({super.key});

  static const List<(String, String, String)> _all = [
    ('onboarding_setup', 'Welcome', R.main),
    ('onboarding_setup', 'Choose your companion', R.companion),
    ('onboarding_setup', 'Restore my progress', R.restore),
    ('onboarding_setup', 'How it works: 1 of 3', R.intro1),
    ('onboarding_setup', 'How it works: 2 of 3', R.intro2),
    ('onboarding_setup', 'How it works: 3 of 3', R.intro3),
    ('onboarding_setup', 'Home: first day', R.homeNew),
    ('onboarding_setup', 'Set up: what you take', R.setupRegimen),
    ('onboarding_setup', 'Set up: your pill', R.setupPill),
    ('onboarding_setup', 'Set up: your injection', R.setupInjection),
    ('onboarding_setup', 'Set up: 2-1-1', R.setupEventDriven),
    ('home_states', 'Home: dose due', R.home),
    ('home_states', 'Late dose: the pet waits', R.waiting),
    ('home_states', 'Home: a day missed', R.homeMissed),
    ('home_states', 'Home: several days away', R.homeAway),
    ('home_states', 'Home: schedule paused', R.homePaused),
    ('home_states', 'Home: injection', R.homeInjection),
    ('home_states', 'Home: 2-1-1', R.homeEvent),
    ('dose_flow', 'Dose logged', R.taken),
    ('dose_flow', 'Dose logged, a bit late', R.takenLate),
    ('dose_flow', 'Honest skip', R.skip),
    ('dose_flow', 'Mood check-in', R.checkin),
    ('schedule', 'My PrEP', R.myPrEP),
    ('schedule', 'Edit your pill', R.editPill),
    ('schedule', 'Edit your injection', R.editInjection),
    ('schedule', 'I picked up more pills', R.addPills),
    ('schedule', 'I had an HIV test', R.logTest),
    ('schedule', 'Edit 2-1-1', R.editEvent),
    ('schedule', 'Pause your schedule', R.pauseConfirm),
    ('schedule', 'My PrEP: paused', R.myPrEPPaused),
    ('schedule', 'Stop your schedule', R.stopConfirm),
    ('schedule', 'Start again', R.resumeConfirm),
    ('mission', 'Start 2-1-1', R.planStart),
    ('mission', '2-1-1 mission', R.mission),
    ('mission', 'Log an exposure', R.logExposure),
    ('mission', '2-1-1: step is late', R.missionLate),
    ('mission', '2-1-1: off plan, check with a clinic', R.missionOffPlan),
    ('mission', '2-1-1: mission complete', R.missionComplete),
    ('help_safety', 'Help card', R.help),
    ('help_safety', 'Clinic list', R.clinicList),
    ('help_safety', 'PIN lock', R.pinSettings),
    ('chat', 'Chat: Gaâmtachi', R.ask),
    ('chat', 'Chat: Gaâmtachi, listening', R.askListening),
    ('chat', 'Chat: Gaâmtachi (offline)', R.askOffline),
    ('chat', 'Before you ask the AI Advisor', R.advisorConsent),
    ('chat', 'Chat: AI Advisor', R.advisorChat),
    ('chat', 'Chat: AI Advisor (offline)', R.advisorOffline),
    ('bong', 'Gaâmtachi\'s room', R.petRoom),
    ('bong', 'Gaâmtachi shop', R.shop),
    ('bong', 'Rewards', R.rewards),
    ('bong', 'How coins work', R.earnCoins),
    ('bong', 'Our journey', R.journey),
    ('bong', 'Milestone gift', R.milestone),
    ('bong', 'Learning card', R.learnCard),
    ('bong', 'Catch the stars', R.miniGame),
    ('settings', 'Settings', R.settings),
    ('settings', 'Your companion', R.companionSettings),
    ('settings', 'My history and settings', R.myData),
    ('settings', 'Privacy and reminders', R.privacy),
    ('settings', 'Consent history', R.consentHistory),
    ('settings', 'What Gaâmtachi remembers', R.petMemory),
    ('settings', 'What the Advisor remembers', R.advisorMemory),
    ('settings', 'Phone performance', R.performance),
    ('settings', 'My devices', R.devices),
    ('settings', 'Backup', R.backup),
    ('settings', 'Your backup key', R.backupKey),
    ('settings', 'How firm should Gaâmtachi be?', R.petTone),
    ('settings', 'Log out', R.logOut),
    ('settings', 'Language', R.language),
    ('settings', 'Delete my account', R.deleteAccount),
  ];

  @override
  Widget build(BuildContext context) {
    String? group;
    final tiles = <Widget>[];
    for (final e in _all) {
      if (e.$1 != group) {
        group = e.$1;
        tiles.add(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: WS(e.$1.replaceAll('_', ' ').toUpperCase()),
        ));
      }
      tiles.add(WRow(e.$2, to: e.$3));
    }
    tiles.add(const WGap(12));
    tiles.add(WProto('Start the demo over', to: R.home, act: (c) {
      StoreScope.of(c).resetDemo();
      return null;
    }));
    return WScaffold(title: 'All screens (${_all.length})', back: false, children: tiles);
  }
}
