// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../kit.dart';

/// Welcome
class MainScreen extends StatelessWidget {
  const MainScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Welcome',
      back: false,
      children: [
        WPet(label: 'Gaâmtachi says hi', size: 140, mood: WPetMood.calm),
        WH('Welcome'),
        WP('Meet Gaâmtachi, your pet companion.'),
        WLogin(),
      ],
    );
  }
}

/// Choose your companion (First run: species and name)
class CompanionScreen extends StatelessWidget {
  const CompanionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Choose your companion',
      back: false,
      children: [
        WH('Choose your companion'),
        WP(
          'Gaâmtachi will be with you every day. Pick a puppy or a kitten, and give it a name.',
        ),
        WCompanionPicker(firstRun: true),
      ],
    );
  }
}

/// Restore my progress (New screen (not in the mockup))
class RestoreScreen extends StatelessWidget {
  const RestoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Restore my progress',
      children: [
        WPet(
          label: 'Gaâmtachi is glad you are back',
          size: 140,
          mood: WPetMood.happy,
        ),
        WH('Welcome back'),
        WRestore(),
        WLink('Back', to: kBack),
      ],
    );
  }
}

/// How it works: 1 of 3
class Intro1Screen extends StatelessWidget {
  const Intro1Screen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'How it works: 1 of 3',
      back: false,
      children: [
        WPet(label: 'Gaâmtachi waving', size: 140, mood: WPetMood.happy),
        WH('What stays on your phone'),
        WP(
          'Your doses, tests and notes are saved on this phone, encrypted. Only dates and counts are kept. Test results are never asked for.',
        ),
        WBtn('Next', to: R.intro2, primary: true),
        WLink(
          'Skip',
          to: null,
          act: (c) {
            Navigator.of(c).pushNamedAndRemoveUntil(R.home, (_) => false);
            return kStay;
          },
        ),
      ],
    );
  }
}

/// How it works: 2 of 3
class Intro2Screen extends StatelessWidget {
  const Intro2Screen({super.key});

  @override
  Widget build(BuildContext context) {
    final backupAvailable = StoreScope.of(context).backupAvailable;
    return WScaffold(
      title: 'How it works: 2 of 3',
      children: [
        WPet(label: 'Gaâmtachi listening', size: 140, mood: WPetMood.calm),
        WH('Nothing is sent without asking'),
        WP(
          backupAvailable
              ? 'A backup is optional, and it is locked with a key only you hold. The AI Advisor stays off until you agree, and you can change your mind any time in Settings.'
              : 'Your progress is stored on this phone. Cloud backup is unavailable in this build. The AI Advisor stays off until you agree, and you can change your mind any time in Settings.',
        ),
        WBtn('Next', to: R.intro3, primary: true),
        WLink(
          'Skip',
          to: null,
          act: (c) {
            Navigator.of(c).pushNamedAndRemoveUntil(R.home, (_) => false);
            return kStay;
          },
        ),
      ],
    );
  }
}

/// How it works: 3 of 3
class Intro3Screen extends StatelessWidget {
  const Intro3Screen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'How it works: 3 of 3',
      children: [
        WPet(label: 'Gaâmtachi at home', size: 140, mood: WPetMood.calm),
        WH('Private when you need it'),
        WP(
          'Reminders use neutral words. When you leave the app, its screen is hidden. The Help button is always there if something feels urgent.',
        ),
        WBtn(
          'Start with Gaâmtachi',
          to: null,
          primary: true,
          act: (c) {
            Navigator.of(c).pushNamedAndRemoveUntil(R.home, (_) => false);
            return kStay;
          },
        ),
        WLink('Back', to: kBack),
      ],
    );
  }
}

/// Home: first day
class HomeNewScreen extends StatelessWidget {
  const HomeNewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Home: first day',
      back: false,
      nav: 0,
      help: true,
      children: [
        WBubble('Hi, I\'m Gaâmtachi.'),
        WPet(label: 'Gaâmtachi waving', size: 140, mood: WPetMood.happy),
        WCard(
          children: [
            WH('No schedule yet'),
            WP('Set up when you\'re ready. Gaâmtachi is here either way.'),
            WBtn('Set up my PrEP', to: R.setupRegimen, primary: true),
            WBtn('Not now, just say hi', to: R.petRoom),
          ],
        ),
      ],
    );
  }
}

/// Set up: what you take
class SetupRegimenScreen extends StatelessWidget {
  const SetupRegimenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Set up: what you take',
      children: [
        WH('What do you take?'),
        WNote(
          'A clinic can help you choose. The app can\'t choose for you.',
          tone: 'info',
        ),
        WRadio(
          'A pill every day',
          selected: true,
          sub: 'Daily PrEP',
          group: 'regimen',
          value: 'daily',
        ),
        WRadio(
          'Pills around sex (2-1-1)',
          selected: false,
          sub: 'Event-driven',
          group: 'regimen',
          value: 'event',
        ),
        WRadio(
          'An injection at a clinic',
          selected: false,
          sub: 'Every few months',
          group: 'regimen',
          value: 'injection',
        ),
        WBtn(
          'Continue',
          to: null,
          primary: true,
          act: (c) {
            final r = StoreScope.of(c).drafts['regimen'];
            return r == 'injection'
                ? R.setupInjection
                : (r == 'event' ? R.setupEventDriven : R.setupPill);
          },
        ),
        WProto('Prototype: injection path', to: R.setupInjection),
        WProto('Prototype: 2-1-1 path', to: R.setupEventDriven),
      ],
    );
  }
}

/// Set up: your pill
class SetupPillScreen extends StatelessWidget {
  const SetupPillScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Set up: your pill',
      children: [
        WH('Your pill'),
        WField(
          'Nickname (optional)',
          hint: 'e.g. "my blue one"',
          obscure: false,
          lines: 1,
          draft: 'nickname',
        ),
        WS('Colour (optional)'),
        WChips(
          ['White', 'Blue', 'Pink', 'Other'],
          selected: -1,
          draft: 'color',
        ),
        WS('Shape (optional)'),
        WChips(['Round', 'Oval', 'Capsule'], selected: -1, draft: 'shape'),
        WTimeField('Time to take it', draft: 'time', initial: '20:00'),
        WField(
          'Pills in the bottle',
          hint: '30',
          obscure: false,
          lines: 1,
          numeric: true,
          draft: 'pills',
        ),
        WNote(
          'Reminders say "Time to feed your pet". You can change the words in Privacy and reminders. When you save, your phone will ask to allow notifications.',
          tone: 'info',
        ),
        WBtn(
          'Save and start',
          to: R.home,
          primary: true,
          act: (c) {
            final s = StoreScope.of(c);
            final err = s.dailyError();
            if (err != null) {
              wSnack(c, err);
              return kStay;
            }
            s.startDaily();
            s.requestReminderPermission();
            return null;
          },
        ),
      ],
    );
  }
}

/// Set up: your injection
class SetupInjectionScreen extends StatelessWidget {
  const SetupInjectionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Set up: your injection',
      children: [
        WH('Your injection'),
        WDateField('Last injection date', draft: 'lastInj', future: false),
        WDateField('Next visit', draft: 'nextInj', future: true),
        WSwitch('Remind me before the visit', on: true, draft: 'remindVisit'),
        WNote(
          'The injection itself happens at a clinic. When you save, your phone will ask to allow notifications.',
          tone: 'info',
        ),
        WBtn(
          'Save and start',
          to: R.home,
          primary: true,
          act: (c) {
            final s = StoreScope.of(c);
            final err = s.injectionError();
            if (err != null) {
              wSnack(c, err);
              return kStay;
            }
            s.startInjection();
            s.requestReminderPermission();
            return null;
          },
        ),
      ],
    );
  }
}

/// Set up: 2-1-1
class SetupEventDrivenScreen extends StatelessWidget {
  const SetupEventDrivenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Set up: 2-1-1',
      children: [
        WH('Pills around sex'),
        WCheck(
          'I confirm I am a man who has sex with men',
          on: false,
          draft: 'confirmMsm',
        ),
        WNote(
          '2-1-1 is recommended for cisgender men who have sex with men.',
          tone: 'info',
        ),
        WField(
          'Pills on hand',
          hint: '12',
          obscure: false,
          lines: 1,
          numeric: true,
          draft: 'pills',
        ),
        WSwitch(
          'Remind me to test for HIV about every 3 months',
          on: true,
          draft: 'testReminder',
        ),
        WNote(
          'There is no daily time. You plan each time. When you save, your phone will ask to allow notifications.',
          tone: 'info',
        ),
        WBtn(
          'Save',
          to: R.home,
          primary: true,
          act: (c) {
            final s = StoreScope.of(c);
            final err = s.eventError();
            if (err != null) {
              wSnack(c, err);
              return kStay;
            }
            s.startEvent();
            s.requestReminderPermission();
            return null;
          },
        ),
      ],
    );
  }
}
