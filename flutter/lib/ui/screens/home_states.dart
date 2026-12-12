// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

/// Home: dose due
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Home: dose due',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('Shall we do tonight\'s dose together?'),
        WPet(label: 'Gaâmtachi smiling', size: 140, mood: WPetMood.happy),
        WCoin(tr('{coins} coins · Visit Gaâmtachi\'s room', {'coins': s.coins}), to: R.petRoom),
        WCard(children: [WS(tr('Tonight\'s dose · {doseStatus}', {'doseStatus': s.doseStatus})), WH(tr('{doseTime}', {'doseTime': s.doseTime})), WS('On time until about 2 hours after'), WBtn('I took it', to: R.taken, primary: true, act: (c) => StoreScope.of(c).logDose()), WBtn('I skipped', to: R.skip)]),
        WLink('My PrEP: edit, pause or stop', to: R.myPrEP),
        WStats([WStat(tr('{streak} days', {'streak': s.streak}), 'Streak', tr('{freezes} freezes left', {'freezes': s.freezes})), WStat(tr('{together} days', {'together': s.together}), 'Together', 'Never resets'), WStat(tr('{supplyValue}', {'supplyValue': s.supplyValue}), 'Supply left', tr('{supplyNote}', {'supplyNote': s.supplyNote}))]),
        WLink('I picked up more pills', to: null, act: (c) => StoreScope.of(c).beginAddPills()),
        WLink('Hide the health screens', to: null, act: (c) { StoreScope.of(c).enterPetOnly(); return kStay; }),
        WProto('Prototype: 5 hours later', to: R.home, act: (c) { StoreScope.of(c).advance(const Duration(hours: 5)); return null; }),
        WProto('Prototype: start the demo over', to: R.home, act: (c) { StoreScope.of(c).resetDemo(); return null; }),
      ],
    );
  }
}

/// Late dose: the pet waits
class WaitingScreen extends StatelessWidget {
  const WaitingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Late dose: the pet waits',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('I\'m waiting. No rush.'),
        WPet(label: 'Gaâmtachi with a small bag', size: 140, mood: WPetMood.waiting),
        WCoin(tr('{coins} coins · Visit Gaâmtachi\'s room', {'coins': s.coins}), to: R.petRoom),
        WCard(children: [WS('Tonight\'s dose'), WP('A few hours late still counts. Log it when you take it.'), WBtn('I took it', to: R.takenLate, primary: true, act: (c) => StoreScope.of(c).logDose()), WBtn('Tell Gaâmtachi why I skipped', to: R.skip)]),
        WStats([WStat(tr('{streak} days', {'streak': s.streak}), 'Streak', 'A freeze can protect it'), WStat(tr('{together} days', {'together': s.together}), 'Together', 'Never resets')]),
        WLink('I picked up more pills', to: null, act: (c) => StoreScope.of(c).beginAddPills()),
        WProto('Prototype: next morning', to: R.home, act: (c) { StoreScope.of(c).advanceToNext(8, 30); return null; }),
      ],
    );
  }
}

/// Home: a day missed
class HomeMissedScreen extends StatelessWidget {
  const HomeMissedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Home: a day missed',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('I waited for you. I\'m not upset.'),
        WPet(label: 'Gaâmtachi waiting calmly', size: 140, mood: WPetMood.waiting),
        WCard(tone: 'warn', children: [WH('Yesterday\'s 8:00 pm dose wasn\'t logged'), WP('What happened?'), WBtn('I took it, log it now', to: R.takenLate, primary: true, act: (c) => StoreScope.of(c).logDose()), WBtn('I skipped it', to: R.skip), WLink('I\'m not sure what to do', to: R.help)]),
        WNote('Your streak starts again from here. Your days together never reset, and nothing you\'ve earned was taken away.', tone: 'good'),
        WStats([WStat(tr('{streak} days', {'streak': s.streak}), 'Streak', 'A fresh start'), WStat(tr('{together} days', {'together': s.together}), 'Together', 'Never resets')]),
        WProto('Prototype: 3 days later', to: R.home, act: (c) { StoreScope.of(c).advance(const Duration(days: 3)); return null; }),
      ],
    );
  }
}

/// Home: several days away
class HomeAwayScreen extends StatelessWidget {
  const HomeAwayScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Home: several days away',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('I\'ve missed you.'),
        WPet(label: 'Gaâmtachi waiting', size: 140, mood: WPetMood.waiting),
        WCard(children: [WH('It\'s been a few days'), WP('How are things?'), WBtn('I\'m back', to: R.home, primary: true, act: (c) { StoreScope.of(c).resumeSchedule(); return null; }), WBtn('I stopped or want a break', to: R.pauseConfirm), WBtn('I need advice', to: R.help)]),
        WNote('A clinic can tell you what to do next if you have missed several days.', tone: 'info'),
        WS('Threshold is a starting value: about 3 days.'),
      ],
    );
  }
}

/// Home: schedule paused
class HomePausedScreen extends StatelessWidget {
  const HomePausedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Home: schedule paused',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('Take your time. I\'m here.'),
        WPet(label: 'Gaâmtachi resting', size: 140, mood: WPetMood.waiting),
        WCard(children: [WH(tr('Paused since {pausedSince}', {'pausedSince': s.pausedSince})), WP('No reminders. Your streak waits and nothing is lost.'), WBtn('Start again', to: R.resumeConfirm, primary: true), WBtn('See details', to: R.myPrEPPaused)]),
        WCoin(tr('{coins} coins · Visit Gaâmtachi\'s room', {'coins': s.coins}), to: R.petRoom),
      ],
    );
  }
}

/// Home: injection
class HomeInjectionScreen extends StatelessWidget {
  const HomeInjectionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Home: injection',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('Next visit is coming up.'),
        WPet(label: 'Gaâmtachi smiling', size: 140, mood: WPetMood.happy),
        WCard(children: [WS('Next injection'), WH(tr('{nextInjection}', {'nextInjection': s.nextInjection})), WP('Your clinic gives the injection.'), WBtn('I got my injection', to: null, primary: true, act: (c) { StoreScope.of(c).injectionDone(); return kStay; }), WBtn('Change the date', to: R.setupInjection), WBtn('Find a clinic', to: R.clinicList)]),
        WStats([WStat('3', 'Visits done', 'So far'), WStat(tr('{together} days', {'together': s.together}), 'Together', 'Never resets')]),
        WCoin(tr('{coins} coins · Visit Gaâmtachi\'s room', {'coins': s.coins}), to: R.petRoom),
      ],
    );
  }
}

/// Home: 2-1-1
class HomeEventScreen extends StatelessWidget {
  const HomeEventScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Home: 2-1-1',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('Ready when you are.'),
        WPet(label: 'Gaâmtachi ready', size: 140, mood: WPetMood.happy),
        WCard(children: [WH('No plan right now'), WP(tr('{pillsLeft} pills left · next HIV test: {nextTestReminderText}', {'pillsLeft': s.pillsLeft, 'nextTestReminderText': s.nextTestReminderText})), WBtn('I\'m planning sex: start 2-1-1', to: R.planStart, primary: true), WBtn('Log an exposure', to: R.logExposure)]),
        WLink('I picked up more pills', to: null, act: (c) => StoreScope.of(c).beginAddPills()),
        WLink('I had an HIV test', to: null, act: (c) => StoreScope.of(c).beginLogTest()),
        WLink('Open my mission', to: R.mission),
        WCoin(tr('{coins} coins · Visit Gaâmtachi\'s room', {'coins': s.coins}), to: R.petRoom),
      ],
    );
  }
}
