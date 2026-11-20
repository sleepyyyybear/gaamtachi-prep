// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

/// My PrEP
class MyPrEPScreen extends StatelessWidget {
  const MyPrEPScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'My PrEP',
      children: [
        WCard(children: [WS('Your schedule'), WH(tr('{scheduleTitle}', {'scheduleTitle': s.scheduleTitle})), WP(tr('{scheduleDetail}', {'scheduleDetail': s.scheduleDetail}))]),
        WBtn('Edit', to: null, act: (c) => StoreScope.of(c).beginEdit()),
        WBtn('Pause', to: R.pauseConfirm),
        WBtn('Stop', to: R.stopConfirm),
        WLink('I had an HIV test', to: null, act: (c) => StoreScope.of(c).beginLogTest()),
        WLink('Change what I take', to: R.setupRegimen),
      ],
    );
  }
}

/// Edit your pill
class EditPillScreen extends StatelessWidget {
  const EditPillScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Edit your pill',
      children: [
        WH('Edit your pill'),
        WField('Nickname (optional)', hint: 'e.g. "my blue one"', obscure: false, lines: 1, draft: 'nickname'),
        WS('Colour (optional)'),
        WChips(['White', 'Blue', 'Pink', 'Other'], selected: -1, draft: 'color'),
        WS('Shape (optional)'),
        WChips(['Round', 'Oval', 'Capsule'], selected: -1, draft: 'shape'),
        WTimeField('Time to take it', draft: 'time', initial: '20:00'),
        WField('Pills in the bottle', hint: '30', obscure: false, lines: 1, numeric: true, draft: 'pills'),
        WNote('A new time starts from your next dose. Earlier doses are not counted late.', tone: 'info'),
        WBtn('Save', to: kBack, primary: true, act: (c) { final s = StoreScope.of(c); final err = s.editPillError(); if (err != null) { wSnack(c, err); return kStay; } s.saveEdit(); wSnack(c, 'Saved'); return null; }),
        WLink('Cancel', to: kBack),
      ],
    );
  }
}

/// Edit your injection
class EditInjectionScreen extends StatelessWidget {
  const EditInjectionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Edit your injection',
      children: [
        WH('Edit your injection'),
        WDateField('Next visit', draft: 'nextInj', future: true),
        WSwitch('Remind me before the visit', on: true, draft: 'remindVisit'),
        WNote('The injection itself happens at a clinic.', tone: 'info'),
        WBtn('Save', to: kBack, primary: true, act: (c) { final s = StoreScope.of(c); final err = s.editInjectionError(); if (err != null) { wSnack(c, err); return kStay; } s.saveEdit(); wSnack(c, 'Saved'); return null; }),
        WLink('Cancel', to: kBack),
      ],
    );
  }
}

/// I picked up more pills
class AddPillsScreen extends StatelessWidget {
  const AddPillsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'I picked up more pills',
      children: [
        WPet(label: 'Gaâmtachi with a bag', size: 100, mood: WPetMood.waiting),
        WH('Picked up more pills?'),
        WP(tr('You have {pillsLeft} pills now. How many did you get?', {'pillsLeft': s.pillsLeft})),
        WField('Pills picked up', hint: '30', obscure: false, lines: 1, numeric: true, draft: 'addPills'),
        WNote('This adds to what you have. To correct the total, use Edit in My PrEP.', tone: 'info'),
        WBtn('Add them', to: kBack, primary: true, act: (c) { final s = StoreScope.of(c); final err = s.addPillsError(); if (err != null) { wSnack(c, err); return kStay; } s.addPills(); wSnack(c, tr('Added. You now have {n} pills.', {'n': s.pillsLeft})); return null; }),
        WLink('Cancel', to: kBack),
      ],
    );
  }
}

/// I had an HIV test
class LogTestScreen extends StatelessWidget {
  const LogTestScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'I had an HIV test',
      children: [
        WPet(label: 'Gaâmtachi with you', size: 100, mood: WPetMood.calm),
        WH('Log an HIV test'),
        WP(tr('Testing regularly is part of looking after yourself. Last test logged: {lastTestText}.', {'lastTestText': s.lastTestText})),
        WDateField('Date of the test', draft: 'testDate', future: false),
        WSwitch('Remind me to test again in about 3 months', on: true, draft: 'testReminder'),
        WNote('Gaâmtachi does not ask for your result and does not keep it. If you have questions about a result, a clinic can help.', tone: 'info'),
        WBtn('Save', to: kBack, primary: true, act: (c) { final s = StoreScope.of(c); final err = s.logTestError(); if (err != null) { wSnack(c, err); return kStay; } s.saveTest(); wSnack(c, s.testSavedMessage); return null; }),
        WLink('Find a clinic', to: R.clinicList),
        WLink('Cancel', to: kBack),
        WS('Wording is a draft for clinician review.'),
      ],
    );
  }
}

/// Edit 2-1-1
class EditEventScreen extends StatelessWidget {
  const EditEventScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Edit 2-1-1',
      children: [
        WH('Edit 2-1-1'),
        WField('Pills on hand', hint: '12', obscure: false, lines: 1, numeric: true, draft: 'pills'),
        WSwitch('Remind me to test for HIV about every 3 months', on: true, draft: 'testReminder'),
        WBtn('Save', to: kBack, primary: true, act: (c) { final s = StoreScope.of(c); final err = s.editEventError(); if (err != null) { wSnack(c, err); return kStay; } s.saveEdit(); wSnack(c, 'Saved'); return null; }),
        WLink('Cancel', to: kBack),
      ],
    );
  }
}

/// Pause your schedule
class PauseConfirmScreen extends StatelessWidget {
  const PauseConfirmScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Pause your schedule',
      children: [
        WPet(label: 'Gaâmtachi resting', size: 140, mood: WPetMood.waiting),
        WH('Pause your schedule?'),
        WP('Reminders stop. Your streak waits and nothing you\'ve earned is lost. I\'ll check in gently after a while.'),
        WNote('Pausing because of side effects? A clinic can help.', tone: 'warn'),
        WBtn('Yes, pause', to: R.home, primary: true, act: (c) { StoreScope.of(c).pauseSchedule(); return null; }),
        WBtn('Keep my schedule', to: R.myPrEP),
        WLink('Find a clinic', to: R.clinicList),
      ],
    );
  }
}

/// My PrEP: paused
class MyPrEPPausedScreen extends StatelessWidget {
  const MyPrEPPausedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'My PrEP: paused',
      children: [
        WCard(children: [WS('Status'), WH(tr('Paused since {pausedSince}', {'pausedSince': s.pausedSince})), WP('Streak waiting. Days together keep counting.')]),
        WBtn('Start again', to: R.resumeConfirm, primary: true),
        WBtn('Edit my schedule', to: null, act: (c) => StoreScope.of(c).beginEdit()),
        WLink('I had an HIV test', to: null, act: (c) => StoreScope.of(c).beginLogTest()),
        WLink('Stop for good', to: R.stopConfirm),
      ],
    );
  }
}

/// Stop your schedule
class StopConfirmScreen extends StatelessWidget {
  const StopConfirmScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Stop your schedule',
      children: [
        WH('Stop your schedule?'),
        WNote('Stopping PrEP is a medical decision. Please talk to a clinic first. [Wording for clinician review]', tone: 'review'),
        WBtn('Find a clinic', to: R.clinicList),
        WP('Your history and days together stay. You can set up a new schedule any time.'),
        WBtn('Stop my schedule', to: R.home, primary: true, act: (c) { StoreScope.of(c).stopSchedule(); return null; }),
        WLink('Keep my schedule', to: R.myPrEP),
      ],
    );
  }
}

/// Start again
class ResumeConfirmScreen extends StatelessWidget {
  const ResumeConfirmScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Start again',
      children: [
        WPet(label: 'Gaâmtachi happy', size: 140, mood: WPetMood.happy),
        WH('Welcome back'),
        WP('Your streak and your days together are still here.'),
        WNote('After a break a clinic may want to check something first. The app can\'t decide that. [Wording for clinician review]', tone: 'review'),
        WBtn('Start tonight', to: R.home, primary: true, act: (c) { StoreScope.of(c).resumeSchedule(); return null; }),
        WBtn('Check with my clinic first', to: R.clinicList),
        WBtn('Change the time first', to: null, act: (c) => StoreScope.of(c).beginEdit()),
      ],
    );
  }
}
