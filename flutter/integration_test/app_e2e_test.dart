import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';

final _testNow = DateTime(2026, 10, 23, 20, 5);

final _registeredRoutes = <String>[
  R.index,
  R.main,
  R.companion,
  R.restore,
  R.intro1,
  R.intro2,
  R.intro3,
  R.homeNew,
  R.setupRegimen,
  R.setupPill,
  R.setupInjection,
  R.setupEventDriven,
  R.home,
  R.waiting,
  R.homeMissed,
  R.homeAway,
  R.homePaused,
  R.homeInjection,
  R.homeEvent,
  R.taken,
  R.takenLate,
  R.skip,
  R.checkin,
  R.myPrEP,
  R.editPill,
  R.editInjection,
  R.addPills,
  R.logTest,
  R.editEvent,
  R.pauseConfirm,
  R.myPrEPPaused,
  R.stopConfirm,
  R.resumeConfirm,
  R.planStart,
  R.mission,
  R.logExposure,
  R.missionLate,
  R.missionOffPlan,
  R.missionComplete,
  R.help,
  R.clinicList,
  R.pinSettings,
  R.ask,
  R.askListening,
  R.askOffline,
  R.advisorConsent,
  R.advisorChat,
  R.advisorOffline,
  R.petRoom,
  R.shop,
  R.rewards,
  R.earnCoins,
  R.journey,
  R.milestone,
  R.learnCard,
  R.miniGame,
  R.settings,
  R.companionSettings,
  R.myData,
  R.privacy,
  R.consentHistory,
  R.petMemory,
  R.advisorMemory,
  R.performance,
  R.devices,
  R.backup,
  R.backupKey,
  R.petTone,
  R.logOut,
  R.language,
  R.deleteAccount,
];

AppStore _newStore({bool seedDemo = false}) =>
    AppStore(seedDemo: seedDemo, start: _testNow, clock: () => _testNow);

Future<void> _launch(
  WidgetTester tester,
  AppStore store, {
  String route = R.main,
}) async {
  await tester.pumpWidget(GaamtachiApp(key: ValueKey(store), store: store, initialRoute: route));
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  if (finder.evaluate().isEmpty) {
    for (var i = 0; i < 20; i++) {
      final scrollable = find.byType(Scrollable);
      if (scrollable.evaluate().isEmpty) break;
      await tester.drag(scrollable.first, const Offset(0, -300));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) break;
    }
  }
  expect(finder, findsWidgets, reason: 'Missing tappable text: $text');
  final target = finder.first;
  try {
    await tester.ensureVisible(target);
  } catch (_) {}
  await tester.tap(target, warnIfMissed: false);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _enterField(
  WidgetTester tester,
  String label,
  String value,
) async {
  final finder = find.byWidgetPredicate(
    (widget) =>
        widget is TextField &&
        (widget.decoration?.labelText == label ||
            (label == 'Enter your PIN' &&
                (widget.decoration?.labelText == 'PIN' ||
                    widget.decoration?.labelText == 'Enter your PIN'))),
  );
  if (finder.evaluate().isEmpty) {
    for (var i = 0; i < 20; i++) {
      final scrollable = find.byType(Scrollable);
      if (scrollable.evaluate().isEmpty) break;
      await tester.drag(scrollable.first, const Offset(0, -300));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      if (finder.evaluate().isNotEmpty) break;
    }
  }
  expect(finder, findsOneWidget, reason: 'Missing text field: $label');
  try {
    await tester.ensureVisible(finder);
  } catch (_) {}
  await tester.enterText(finder, value);
  await tester.pump();
}

Future<void> _tapBottomNav(WidgetTester tester, String label) async {
  final finder = find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );
  expect(finder, findsOneWidget, reason: 'Missing bottom navigation: $label');
  await tester.tap(finder);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _completeOnboarding(WidgetTester tester) async {
  await _tapText(tester, 'Continue without signing in');
  await _tapText(tester, 'Continue');
  await _tapText(tester, 'Next');
  await _tapText(tester, 'Next');
  await _tapText(tester, 'Start with Gaâmtachi');
  expect(find.text('Home: first day'), findsOneWidget);
}

Future<void> _setupDailyPill(
  WidgetTester tester,
  AppStore store, {
  String pills = '30',
}) async {
  await _launch(tester, store);
  await _completeOnboarding(tester);
  await _tapText(tester, 'Set up my PrEP');
  await _tapText(tester, 'A pill every day');
  await _tapText(tester, 'Continue');
  await _enterField(tester, 'Pills in the bottle', pills);
  await _tapText(tester, 'Save and start');
  expect(find.text('Home: dose due'), findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    L10n.lang = AppLang.en;
    L10n.petName = L10n.defaultPetName;
  });

  group('app UI end-to-end flows', () {
    late AppStore store;

    setUp(() {
      store = _newStore();
    });

    tearDown(() async {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    });

    testWidgets(
      'onboarding, daily dose, check-in, companion tabs, and settings',
      (tester) async {
        await _launch(tester, store);
        await _completeOnboarding(tester);

        await _tapText(tester, 'Set up my PrEP');
        await _tapText(tester, 'A pill every day');
        await _tapText(tester, 'Continue');
        await _enterField(tester, 'Pills in the bottle', '30');
        await _tapText(tester, 'Save and start');

        expect(find.text('Home: dose due'), findsOneWidget);
        await _tapText(tester, 'I took it');
        expect(find.text('Dose logged'), findsOneWidget);
        await _tapText(tester, 'Mood check-in');
        await _tapText(tester, 'Done, +2 coins');
        expect(store.p.pillsLeft, 29);
        expect(
          store.log.any((event) => event.type == EventType.doseTaken),
          isTrue,
        );

        await _tapText(tester, 'I need help');
        expect(find.text('Help card'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();

        await _tapText(tester, 'Hide the health screens');
        expect(find.text('Feed'), findsOneWidget);
        await _tapText(tester, 'Unlock');
        expect(find.text('Home: dose due'), findsOneWidget);

        await _tapBottomNav(tester, 'Gaâmtachi');
        expect(find.text('Gaâmtachi\'s room'), findsOneWidget);
        await _tapText(tester, 'Chat');
        expect(find.text('Chat: Gaâmtachi'), findsOneWidget);

        final chatInput = find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.hintText == 'Ask Gaâmtachi…',
        );
        await tester.enterText(chatInput, 'Hello');
        await tester.tap(find.byTooltip('Send'));
        await tester.pumpAndSettle();
        expect(store.petChat.last.who, 'pet');
        expect(store.petChat.last.text, isNotEmpty);

        await _tapText(tester, 'Shop');
        expect(find.text('Gaâmtachi shop'), findsOneWidget);
        await _tapText(tester, 'Rewards');
        expect(find.text('Rewards'), findsWidgets);
        await _tapBottomNav(tester, 'Settings');
        expect(find.text('Settings'), findsWidgets);

        await _tapText(tester, 'Privacy and reminders');
        final wasHidden = store.hideOnLeave;
        await _tapText(tester, 'Hide the app when I leave it');
        expect(store.hideOnLeave, isNot(wasHidden));
        await tester.pageBack();
        await tester.pumpAndSettle();

        await _tapText(tester, 'Language');
        await _tapText(tester, 'Tiếng Việt');
        expect(store.lang, AppLang.vi);
      },
    );

    testWidgets('PIN settings protect and unlock the app overlay', (
      tester,
    ) async {
      await _launch(tester, store, route: R.homeNew);
      await _tapBottomNav(tester, 'Settings');
      await _tapText(tester, 'Privacy and reminders');
      await _tapText(tester, 'PIN lock');

      await _enterField(tester, 'New PIN', '2580');
      await _enterField(tester, 'Repeat the PIN', '2580');
      await _tapText(tester, 'Turn on PIN lock');
      expect(store.pinOn, isTrue);

      store.lockNow();
      await tester.pumpAndSettle();
      expect(find.text('Enter your PIN'), findsOneWidget);
      await _enterField(tester, 'Enter your PIN', '2580');
      await _tapText(tester, 'Unlock');
      expect(store.locked, isFalse);
      expect(find.text('PIN lock'), findsWidgets);
    });

    testWidgets('injection setup reaches the injection home and logs a visit', (
      tester,
    ) async {
      await _launch(tester, store);
      await _completeOnboarding(tester);
      await _tapText(tester, 'Set up my PrEP');
      await _tapText(tester, 'An injection at a clinic');
      await _tapText(tester, 'Continue');

      await _tapText(tester, 'Choose a date');
      await _tapText(tester, 'OK');
      await _tapText(tester, 'Choose a date');
      await _tapText(tester, '24');
      await _tapText(tester, 'OK');
      await _tapText(tester, 'Save and start');

      expect(find.text('Home: injection'), findsOneWidget);
      await _tapText(tester, 'I got my injection');
      expect(store.p.nextInjection, isNotNull);
      expect(
        store.log.any((event) => event.type == EventType.clinicVisit),
        isTrue,
      );
    });

    testWidgets('2-1-1 setup starts a mission and records an exposure', (
      tester,
    ) async {
      await _launch(tester, store);
      await _completeOnboarding(tester);
      await _tapText(tester, 'Set up my PrEP');
      await _tapText(tester, 'Pills around sex (2-1-1)');
      await _tapText(tester, 'Continue');

      await _tapText(tester, 'I confirm I am a man who has sex with men');
      await _enterField(tester, 'Pills on hand', '12');
      await _tapText(tester, 'Save');
      expect(find.text('Home: 2-1-1'), findsOneWidget);

      await _tapText(tester, 'I\'m planning sex: start 2-1-1');
      await _tapText(tester, 'Start my plan');
      expect(find.text('2-1-1 mission'), findsOneWidget);
      await _tapText(tester, 'I took it');
      await _tapText(tester, 'Another exposure? Log it');
      await _tapText(tester, 'Yes');

      expect(find.text('2-1-1 mission'), findsOneWidget);
      expect(store.p.mission.exposureLogged, isTrue);
    });

    testWidgets('daily pill lifecycle: skip dose records honest skip', (
      tester,
    ) async {
      await _setupDailyPill(tester, store);
      await _tapText(tester, 'I skipped');
      expect(find.text('Honest skip'), findsOneWidget);
      await _tapText(tester, 'Done');
      expect(find.text('Home: dose due'), findsOneWidget);
      expect(store.pillsLeft, 30);
      expect(
        store.log.any((event) => event.type == EventType.doseSkipped),
        isTrue,
      );
    });

    testWidgets(
      'clock advances transition home through waiting, missed, and away states',
      (tester) async {
        await _setupDailyPill(tester, store);

        // Advance past dose time to enter waiting window
        store.advanceToNext(20, 0);
        store.advance(const Duration(hours: 5));
        await tester.pumpAndSettle();
        expect(find.text('Late dose: the pet waits'), findsOneWidget);
        await _tapText(tester, 'I took it');
        expect(find.text('Dose logged, a bit late'), findsOneWidget);
        await _tapText(tester, 'Home');

        // Advance past moderateMax into missed state
        store.advance(const Duration(hours: 34));
        await tester.pumpAndSettle();
        expect(find.text('Home: a day missed'), findsOneWidget);
        await _tapText(tester, 'I took it, log it now');
        expect(find.text('Dose logged, a bit late'), findsOneWidget);
        await _tapText(tester, 'Home');

        // Advance several days into away state at dose time
        store.advance(const Duration(days: 4, hours: 11));
        await tester.pumpAndSettle();
        expect(find.text('Home: several days away'), findsOneWidget);
        await _tapText(tester, 'I\'m back');
        expect(find.text('Home: dose due'), findsOneWidget);
      },
    );

    testWidgets('regimen pause, resume, and stop flow', (tester) async {
      await _setupDailyPill(tester, store);

      // Pause schedule
      await _tapText(tester, 'My PrEP: edit, pause or stop');
      expect(find.text('My PrEP'), findsOneWidget);
      await _tapText(tester, 'Pause');
      expect(find.text('Pause your schedule'), findsOneWidget);
      await _tapText(tester, 'Yes, pause');
      expect(find.text('Home: schedule paused'), findsOneWidget);
      expect(store.p.scheduleStatus, ScheduleStatus.paused);
      expect(
        store.log.any((event) => event.type == EventType.schedulePaused),
        isTrue,
      );

      // Resume schedule
      await _tapText(tester, 'Start again');
      expect(find.text('Start again'), findsOneWidget);
      await _tapText(tester, 'Start tonight');
      expect(find.text('Home: dose due'), findsOneWidget);
      expect(store.p.scheduleStatus, ScheduleStatus.active);
      expect(
        store.log.any((event) => event.type == EventType.scheduleResumed),
        isTrue,
      );

      // Stop schedule
      await _tapText(tester, 'My PrEP: edit, pause or stop');
      await _tapText(tester, 'Stop');
      expect(find.text('Stop your schedule'), findsOneWidget);
      await _tapText(tester, 'Stop my schedule');
      expect(find.text('Home: first day'), findsOneWidget);
      expect(store.p.scheduleStatus, ScheduleStatus.stopped);
      expect(
        store.log.any((event) => event.type == EventType.scheduleStopped),
        isTrue,
      );
    });

    testWidgets('supply refill adds pills and logs supply update event', (
      tester,
    ) async {
      await _setupDailyPill(tester, store, pills: '10');
      expect(store.pillsLeft, 10);

      await _tapText(tester, 'I picked up more pills');
      expect(find.text('I picked up more pills'), findsOneWidget);
      await _enterField(tester, 'Pills picked up', '30');
      await _tapText(tester, 'Add them');

      expect(store.pillsLeft, 40);
      expect(
        store.log.any(
          (event) =>
              event.type == EventType.supplyUpdated &&
              (event.get<int>('added') ?? 0) == 30,
        ),
        isTrue,
      );
    });

    testWidgets('HIV test logging records test event', (tester) async {
      await _setupDailyPill(tester, store);
      await _tapText(tester, 'My PrEP: edit, pause or stop');
      await _tapText(tester, 'I had an HIV test');
      expect(find.text('I had an HIV test'), findsOneWidget);
      await _tapText(tester, 'Save');
      expect(
        store.log.any((event) => event.type == EventType.hivTestDone),
        isTrue,
      );
    });

    testWidgets('wrong PIN is rejected and keeps app locked', (tester) async {
      await _launch(tester, store, route: R.homeNew);
      await _tapBottomNav(tester, 'Settings');
      await _tapText(tester, 'Privacy and reminders');
      await _tapText(tester, 'PIN lock');

      await _enterField(tester, 'New PIN', '2580');
      await _enterField(tester, 'Repeat the PIN', '2580');
      await _tapText(tester, 'Turn on PIN lock');
      expect(store.pinOn, isTrue);

      store.lockNow();
      await tester.pumpAndSettle();
      expect(find.text('Enter your PIN'), findsOneWidget);

      // Wrong PIN
      await _enterField(tester, 'Enter your PIN', '0000');
      await _tapText(tester, 'Unlock');
      expect(store.locked, isTrue);
      expect(find.text('Enter your PIN'), findsOneWidget);

      // Correct PIN
      await _enterField(tester, 'Enter your PIN', '2580');
      await _tapText(tester, 'Unlock');
      expect(store.locked, isFalse);
    });

    testWidgets('clinic list renders and hotline dialer responds', (
      tester,
    ) async {
      await _launch(tester, store, route: R.clinicList);
      expect(find.text('Find my clinic'), findsOneWidget);
      expect(store.clinicList, isNotEmpty);
      expect(store.hotlineNumber, isNotEmpty);
      await _tapText(
        tester,
        'Call the hotline · ${store.hotlineNumber}',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('language switching updates store and persists across navigation', (
      tester,
    ) async {
      await _launch(tester, store, route: R.homeNew);
      await _tapBottomNav(tester, 'Settings');
      await _tapText(tester, 'Language');
      expect(find.text('Tiếng Việt'), findsOneWidget);

      await _tapText(tester, 'Tiếng Việt');
      expect(store.lang, AppLang.vi);

      await _tapText(tester, 'English');
      expect(store.lang, AppLang.en);
    });
  });

  testWidgets('every registered screen route builds on device', (tester) async {
    final store = _newStore(seedDemo: true);
    try {
      for (final route in _registeredRoutes) {
        await tester.pumpWidget(
          GaamtachiApp(key: ValueKey(route), store: store, initialRoute: route),
        );
        await tester.pump(const Duration(milliseconds: 500));

        expect(
          tester.takeException(),
          isNull,
          reason: 'Screen route failed to build: $route',
        );
        expect(
          find.byType(Scaffold),
          findsWidgets,
          reason: 'Screen route did not render a scaffold: $route',
        );
      }
    } finally {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    }
  });
}
