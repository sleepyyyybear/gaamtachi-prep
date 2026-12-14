import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:home_widget/home_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/identity_wiring.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/content/shop_catalog.dart';
import 'package:gaamtachi/domain/companion.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/home_state.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/services/home_widget_service.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _testNow = DateTime(2026, 10, 23, 20, 5);

final _registeredRoutes = <String>[
  R.login,
  R.main,
  R.companion,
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
  R.petTone,
  R.language,
  R.deleteAccount,
];

AppStore _newStore({
  bool seedDemo = false,
  DeviceProfile? deviceProfile,
  FakeIdentity? googleIdentity,
}) {
  final identity = googleIdentity ?? FakeIdentity(IdentityKind.google);
  final store = AppStore(
    seedDemo: seedDemo,
    deviceProfile: deviceProfile,
    start: _testNow,
    clock: () => _testNow,
    session: AdvisorSession(
      baseUrl: Uri.parse('https://advisor.test'),
      identities: {IdentityKind.google: identity},
      client: MockClient(
        (_) async =>
            http.Response('{"sessionToken":"gs1.e2e","expiresIn":86400}', 200),
      ),
    ),
  );
  store.setLanguage(AppLang.en);
  return store;
}

Future<void> _launch(
  WidgetTester tester,
  AppStore store, {
  String route = R.main,
}) async {
  L10n.lang = AppLang.en;
  await tester.pumpWidget(
    GaamtachiApp(key: ValueKey(store), store: store, initialRoute: route),
  );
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

  // Never chain `.hitTestable()` or `.first` onto a finder whose base may be
  // empty: `_FirstFinder` throws "Bad state: No element" instead of returning
  // an empty result. Resolve a concrete hit-testable widget each pass instead.
  Finder? resolveHitTarget() {
    final matches = find.text(text).evaluate();
    if (matches.isEmpty) return null;
    final button = find.ancestor(
      of: find.byElementPredicate(
        (element) => identical(element, matches.first),
      ),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    );
    final base = button.evaluate().isNotEmpty ? button : find.text(text);
    final hitCandidates = base.hitTestable().evaluate();
    if (hitCandidates.isEmpty) return null;
    return find.byElementPredicate(
      (element) => identical(element, hitCandidates.first),
    );
  }

  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle(const Duration(milliseconds: 50));

  var target = resolveHitTarget();
  for (var i = 0; i < 8 && target == null; i++) {
    final matches = find.text(text).evaluate();
    if (matches.isEmpty) break;
    final scrollable = find.ancestor(
      of: find.byElementPredicate(
        (element) => identical(element, matches.first),
      ),
      matching: find.byType(Scrollable),
    );
    if (scrollable.evaluate().isEmpty) break;
    await tester.drag(scrollable.first, const Offset(0, -120));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    target = resolveHitTarget();
  }
  expect(
    target,
    isNotNull,
    reason: 'Tappable control is not hit-testable after scrolling: $text',
  );
  await tester.tap(target!);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _expectTextVisible(WidgetTester tester, String text) async {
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
  expect(finder, findsWidgets, reason: 'Expected text visible: $text');
}

Future<void> _enterField(
  WidgetTester tester,
  String label,
  String value, {
  bool unfocus = true,
}) async {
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
  // Integration tests use the real text input, so a focused field raises the
  // OS keyboard which can cover controls below it. Drop focus and let the
  // keyboard dismissal settle before continuing.
  if (unfocus) {
    tester.binding.focusManager.primaryFocus?.unfocus();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }
}

Future<void> _tapBottomNav(
  WidgetTester tester,
  String label, {
  bool settle = true,
}) async {
  final finder = find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );
  expect(finder, findsOneWidget, reason: 'Missing bottom navigation: $label');
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  } else {
    await tester.pump(const Duration(milliseconds: 300));
  }
  expect(tester.takeException(), isNull);
}

void _expectFeatureTabs(WidgetTester tester) {
  final roomLabel = tr('Room');
  final tabs = find.ancestor(
    of: find.text(roomLabel),
    matching: find.byType(WTabs),
  );
  expect(tabs, findsOneWidget);

  const expected = <(String, IconData)>[
    ('Room', Icons.home_outlined),
    ('Chat', Icons.chat_bubble_outline),
    ('Shop', Icons.storefront_outlined),
    ('Rewards', Icons.card_giftcard),
  ];
  for (final (labelKey, icon) in expected) {
    final label = tr(labelKey);
    final labelFinder = find.descendant(of: tabs, matching: find.text(label));
    expect(labelFinder, findsOneWidget);
    expect(
      tester.widget<Text>(labelFinder).maxLines,
      1,
      reason: '$label tab label should remain on one line',
    );
    expect(
      tester.widget<Text>(labelFinder).softWrap,
      isFalse,
      reason: '$label tab label should not wrap',
    );
    expect(
      find.descendant(of: tabs, matching: find.byIcon(icon)),
      findsOneWidget,
      reason: '$label tab should show its icon',
    );
  }

  final buttons = find.descendant(
    of: tabs,
    matching: find.byWidgetPredicate(
      (widget) => widget is FilledButton || widget is OutlinedButton,
    ),
  );
  expect(buttons, findsNWidgets(4));
  final sizes = List.generate(4, (i) => tester.getSize(buttons.at(i)));
  expect(
    sizes.every((size) => size == sizes.first),
    isTrue,
    reason: 'Feature tab buttons should have equal dimensions',
  );
}

Future<void> _tapFeatureTab(WidgetTester tester, String label) async {
  final tabs = find.ancestor(
    of: find.text(tr('Room')),
    matching: find.byType(WTabs),
  );
  final button = find.ancestor(
    of: find.descendant(of: tabs, matching: find.text(tr(label))),
    matching: find.byType(OutlinedButton),
  );
  expect(button, findsOneWidget, reason: 'Missing feature tab: $label');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _tapNestedChatTab(WidgetTester tester) async {
  final tabs = find.ancestor(
    of: find.text(tr('FAQs')),
    matching: find.byType(WTabs),
  );
  final button = find.ancestor(
    of: find.descendant(of: tabs, matching: find.text(tr('Chat'))),
    matching: find.byType(OutlinedButton),
  );
  expect(button, findsOneWidget, reason: 'Missing nested Chat tab');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _completeOnboarding(WidgetTester tester) async {
  expect(find.text('Continue with Google'), findsOneWidget);
  expect(find.text('Continue with Apple'), findsNothing);
  await _tapText(tester, 'Continue with Google');
  expect(find.text('Choose your companion'), findsWidgets);
  await _tapText(tester, 'Continue');
  expect(find.text('Home: first day'), findsOneWidget);
}

Future<void> _launchAuthenticated(WidgetTester tester, AppStore store) async {
  await _launch(tester, store);
  await _completeOnboarding(tester);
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

Future<void> _setupEvent211(WidgetTester tester, AppStore store) async {
  await _launchAuthenticated(tester, store);
  await _tapText(tester, 'Set up my PrEP');
  await _tapText(tester, 'Pills around sex (2-1-1)');
  await _tapText(tester, 'Continue');
  await _tapText(tester, 'I confirm I am a man who has sex with men');
  await _enterField(tester, 'Pills on hand', '12');
  await _tapText(tester, 'Save');
  expect(find.text('Home: 2-1-1'), findsOneWidget);
  expect(store.p.regimen, Regimen.event211);
}

void _assertEventLogged(AppStore store, EventType type) {
  expect(
    store.log.any((e) => e.type == type),
    isTrue,
    reason: 'Expected event $type in the in-memory event log',
  );
}

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  await HomeWidgetService.initialize();

  setUp(() {
    L10n.lang = AppLang.en;
    L10n.petName = L10n.defaultPetName;
  });

  testWidgets('Android production config shows Google sign-in', (tester) async {
    if (!Platform.isAndroid) return;

    final signInConfig = await loadNativeSignInConfig();
    expect(signInConfig.googleServerClientId, isNotEmpty);
    expect(
      signInConfig.advisorBaseUrlUri,
      Uri.parse('https://gaamtachi-prep.pages.dev'),
    );
    final store = AppStore(
      seedDemo: false,
      session: openAdvisorSession(signInConfig: signInConfig),
    );
    try {
      await _launch(tester, store);

      expect(store.advisorSignInChoices, [IdentityKind.google]);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(
        find.text('Sign-in is not available in this build.'),
        findsNothing,
      );
    } finally {
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    }
  });

  group('BDD User Journey Confirmation Flows', () {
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

    // =========================================================================
    // FEATURE 1: Daily Oral PrEP Adherence Lifecycle
    // =========================================================================
    testWidgets(
      'Feature 1 (Daily Oral): Onboarding, on-time dose, check-in, and supply tracking',
      (tester) async {
        // GIVEN a new adherent starting Daily PrEP
        await _launch(tester, store);
        await _completeOnboarding(tester);

        // WHEN the user sets up daily regimen with 30 pills
        await _tapText(tester, 'Set up my PrEP');
        await _tapText(tester, 'A pill every day');
        await _tapText(tester, 'Continue');
        await _enterField(tester, 'Pills in the bottle', '30');
        await _tapText(tester, 'Save and start');

        // THEN home shows dose due and event log records setup
        expect(find.text('Home: dose due'), findsOneWidget);
        _assertEventLogged(store, EventType.scheduleStarted);
        expect(store.pillsLeft, 30);
        expect(store.p.streak, 0);

        // WHEN on-time dose is logged
        await _tapText(tester, 'I took it');
        expect(find.text('Dose logged'), findsOneWidget);

        // AND a mood check-in is submitted with a selected face emoji emotion
        await _tapText(tester, 'Mood check-in');
        for (final emoji in ['😣', '😔', '😐', '🙂', '😄']) {
          expect(find.text(emoji), findsOneWidget);
        }
        await _tapText(tester, '😄');
        expect(
          find.text('Love that for you — let\'s celebrate the good energy!'),
          findsOneWidget,
        );
        await _tapText(tester, 'Done, +2 coins');

        // THEN pills decrement, streak/coins advance, and events are recorded
        expect(store.pillsLeft, 29);
        expect(store.p.streak, 1);
        expect(store.p.together, 1);
        _assertEventLogged(store, EventType.doseTaken);
        _assertEventLogged(store, EventType.moodCheckedIn);
        final checkinEvent = store.log.lastWhere(
          (e) => e.type == EventType.moodCheckedIn,
        );
        expect(checkinEvent.payload['mood'], 'great');

        // AND low-supply warning can be refilled
        await _tapBottomNav(tester, 'Home');
        await _tapText(tester, 'I picked up more pills');
        expect(find.text('Picked up more pills?'), findsOneWidget);
        await _enterField(tester, 'Pills picked up', '30');
        await _tapText(tester, 'Add them');
        expect(store.pillsLeft, 59);
        _assertEventLogged(store, EventType.supplyUpdated);
      },
    );

    // =========================================================================
    // FEATURE 2: Shame-Free Adherence & Compassionate Recovery
    // =========================================================================
    testWidgets(
      'Feature 2 (Shame-Free): Honest skip rewards coins and records the current default reason',
      (tester) async {
        // GIVEN an active daily schedule
        await _setupDailyPill(tester, store);
        final coinsBefore = store.p.coins;
        final togetherBefore = store.p.together;

        // WHEN the user logs an honest skip through the current UI
        await _tapText(tester, 'I skipped');
        expect(find.text('Honest skip'), findsOneWidget);
        expect(find.text('Thanks for being honest'), findsOneWidget);
        await _tapText(tester, 'Done');

        // THEN honesty earns small reward, streak pauses, but journey growth continues
        expect(find.text('Home: dose due'), findsOneWidget);
        expect(store.pillsLeft, 30); // Skip does not decrement pills
        expect(
          store.p.coins,
          greaterThan(coinsBefore),
        ); // Rewarded, not punished
        expect(store.p.together, greaterThanOrEqualTo(togetherBefore));
        _assertEventLogged(store, EventType.doseSkipped);
        final skipEvent = store.log.lastWhere(
          (e) => e.type == EventType.doseSkipped,
        );
        expect(skipEvent.payload.keys, unorderedEquals(['due', 'reason']));
        expect(skipEvent.payload['reason'], 'unspecified');
      },
    );

    testWidgets(
      'Feature 2 (Shame-Free): Overdue dose pet waiting, recovery cheer-up, and away state',
      (tester) async {
        // GIVEN an active daily schedule
        await _setupDailyPill(tester, store);

        // WHEN 5 hours elapse past dose time into the waiting window
        store.advanceToNext(20, 0);
        store.advance(const Duration(hours: 5));
        await tester.pumpAndSettle();

        // THEN the pet does NOT leave; it waits with a small bag
        expect(find.text('Late dose: the pet waits'), findsOneWidget);

        // WHEN the late dose is logged
        await _tapText(tester, 'I took it');
        expect(find.text('Dose logged, a bit late'), findsOneWidget);

        // THEN the pet cheers up and returns home
        await _tapText(tester, 'Home');
        expect(find.text('Home: dose due'), findsOneWidget);

        // WHEN a full day is missed without a log
        store.advance(const Duration(hours: 34));
        await tester.pumpAndSettle();

        // THEN non-judgmental guidance is shown ("Don't double up")
        expect(find.text('Home: a day missed'), findsOneWidget);
        await _tapText(tester, 'I took it, log it now');
        await _tapText(tester, 'Home');

        // WHEN user is away for multiple days
        store.advance(const Duration(days: 4, hours: 11));
        await tester.pumpAndSettle();

        // THEN home displays gentle welcome back without backlog penalties
        expect(find.text('Home: several days away'), findsOneWidget);
        await _tapText(tester, 'I\'m back');
        expect(find.text('Home: dose due'), findsOneWidget);
      },
    );

    // =========================================================================
    // FEATURE 3: MSM Event-Driven Prevention (2-1-1 Regimen)
    // =========================================================================
    testWidgets(
      'Feature 3 (2-1-1 MSM): Eligibility confirmation, mission execution, and exposure logging',
      (tester) async {
        // GIVEN a user configuring 2-1-1 on-demand PrEP
        await _setupEvent211(tester, store);

        // THEN 2-1-1 home state is ready
        expect(find.text('Home: 2-1-1'), findsOneWidget);
        expect(store.p.regimen, Regimen.event211);
        _assertEventLogged(store, EventType.scheduleStarted);

        // WHEN planning sex and starting a 2-1-1 mission
        await _tapText(tester, 'I\'m planning sex: start 2-1-1');
        await _tapText(tester, 'Start my plan');
        expect(find.text('2-1-1 mission'), findsOneWidget);
        _assertEventLogged(store, EventType.missionPlanned);

        // AND pre-dose and sex exposure are logged
        await _tapText(tester, 'I took it');
        await _tapText(tester, 'Another exposure? Log it');
        await _tapText(tester, 'Yes');

        // THEN mission tracks exposure and updates state
        expect(find.text('2-1-1 mission'), findsOneWidget);
        expect(store.p.mission.exposureLogged, isTrue);
        _assertEventLogged(store, EventType.exposureLogged);
      },
    );

    // =========================================================================
    // FEATURE 4: Emergency PEP Escalation & Safety Net
    // =========================================================================
    testWidgets('Feature 4 (Safety Net): Help screen shows check-in option', (
      tester,
    ) async {
      // GIVEN user opens the help card
      await _launchAuthenticated(tester, store);
      await _tapText(tester, 'I need help');

      // THEN the renamed Help screen keeps the check-in option without helper labels
      expect(find.text('Help'), findsOneWidget);
      await _expectTextVisible(tester, 'Check on me tomorrow');
      expect(find.text('Check on me tomorrow'), findsOneWidget);
      expect(
        find.text('One gentle message tomorrow morning. It does not say why.'),
        findsNothing,
      );
      expect(
        find.textContaining('This is a fixed message, not written by AI.'),
        findsNothing,
      );
    });

    testWidgets(
      'Feature 4 (Safety Net): Clinic list renders without invoking the dialer',
      (tester) async {
        // GIVEN user opens the clinic list
        await _launchAuthenticated(tester, store);
        await _tapText(tester, 'I need help');
        await _tapText(tester, 'Open the clinic list');
        expect(find.text('Find my clinic'), findsOneWidget);
        expect(store.clinicList, isNotEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Feature 4 (Safety Net): Exposure without valid pre-dose routes to emergency help',
      (tester) async {
        // GIVEN a 2-1-1 user logging an unexpected exposure
        await _setupEvent211(tester, store);
        await _tapText(tester, 'Log an exposure');
        expect(find.text('Log an exposure'), findsWidgets);
        expect(
          find.text('Did you take 2 pills, 2 to 24 hours before?'),
          findsOneWidget,
        );

        // WHEN user answers "No" to the pre-dose question
        await _tapText(tester, 'No');

        // THEN user is immediately routed to the fixed emergency Help Card
        expect(find.text('Help'), findsOneWidget);
      },
    );

    // =========================================================================
    // FEATURE 5: Discretion, Camouflage & Casual Disclosure Defense
    // =========================================================================
    testWidgets(
      'Feature 5 (Camouflage): PIN protection, hide on leave, and failed PIN rejection',
      (tester) async {
        // GIVEN user configures PIN lock in Settings
        await _launchAuthenticated(tester, store);
        await _tapBottomNav(tester, 'Settings');
        await _tapText(tester, 'Privacy and reminders');

        // Verify hideOnLeave toggles and restore its default before PIN entry
        final wasHidden = store.hideOnLeave;
        await _tapText(tester, 'Hide the app when I leave it');
        expect(store.hideOnLeave, isNot(wasHidden));
        await _tapText(tester, 'Hide the app when I leave it');
        expect(store.hideOnLeave, wasHidden);

        // Enable PIN
        await _tapText(tester, 'PIN lock');
        await _enterField(tester, 'New PIN', '2580');
        await _enterField(tester, 'Repeat the PIN', '2580');
        await _tapText(tester, 'Turn on PIN lock');
        expect(store.pinOn, isTrue);
        expect(await store.pinGuard.matches('2580'), isTrue);

        // WHEN the app is locked
        store.lockNow();
        await tester.pumpAndSettle();
        expect(find.text('Enter your PIN'), findsOneWidget);

        // THEN wrong PIN keeps app locked
        await _enterField(tester, 'Enter your PIN', '0000', unfocus: false);
        await _tapText(tester, 'Unlock');
        expect(store.locked, isTrue);

        // AND correct PIN unlocks the app
        await _enterField(tester, 'Enter your PIN', '2580', unfocus: false);
        final pinField = find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.labelText == 'PIN',
        );
        expect(tester.widget<TextField>(pinField).controller!.text, '2580');
        await _tapText(tester, 'Unlock');
        expect(
          store.locked,
          isFalse,
          reason: 'Correct PIN did not unlock the signed-in app',
        );
      },
    );

    testWidgets(
      'Feature 5 (Camouflage): In-app hide mode masks health screens into pet care',
      (tester) async {
        // GIVEN user is on home screen
        await _setupDailyPill(tester, store);

        // WHEN user taps "Hide the health screens"
        await _tapText(tester, 'Hide the health screens');

        // THEN health tabs are concealed, displaying pet care (Feed)
        expect(find.text('Feed'), findsOneWidget);

        // WHEN user taps Unlock
        await _tapText(tester, 'Unlock');

        // THEN health screens return
        expect(find.text('Home: dose due'), findsOneWidget);
      },
    );

    // =========================================================================
    // FEATURE 6: Clinical Regimen Transitions & Schedule Pausing
    // =========================================================================
    testWidgets(
      'Feature 6 (Schedule Lifecycle): Edit, pause, resume, and stop daily schedule',
      (tester) async {
        await _setupDailyPill(tester, store);

        // WHEN editing the active schedule's pill supply
        await _tapText(tester, 'My PrEP: edit, pause or stop');
        await _tapText(tester, 'Edit');
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Edit your pill'),
          ),
          findsOneWidget,
        );
        await _enterField(tester, 'Pills in the bottle', '25');
        await _tapText(tester, 'Save');

        // THEN the active regimen remains daily and the edit is recorded
        expect(store.p.regimen, Regimen.daily);
        expect(store.pillsLeft, 25);
        _assertEventLogged(store, EventType.scheduleEdited);
        final editEvent = store.log.lastWhere(
          (e) => e.type == EventType.scheduleEdited,
        );
        expect(editEvent.payload['pills'], 25);

        // WHEN pausing schedule
        expect(find.text('My PrEP'), findsOneWidget);
        await _tapText(tester, 'Pause');
        await _tapText(tester, 'Yes, pause');

        // THEN schedule is paused and recorded in event log
        expect(find.text('Home: schedule paused'), findsOneWidget);
        expect(store.p.scheduleStatus, ScheduleStatus.paused);
        _assertEventLogged(store, EventType.schedulePaused);

        // WHEN resuming schedule
        await _tapText(tester, 'Start again');
        await _tapText(tester, 'Start tonight');

        // THEN schedule is active again
        expect(find.text('Home: dose due'), findsOneWidget);
        expect(store.p.scheduleStatus, ScheduleStatus.active);
        _assertEventLogged(store, EventType.scheduleResumed);

        // WHEN stopping schedule
        await _tapText(tester, 'My PrEP: edit, pause or stop');
        await _tapText(tester, 'Stop');
        await _tapText(tester, 'Stop my schedule');

        // THEN schedule stops cleanly
        expect(find.text('Home: first day'), findsOneWidget);
        expect(store.p.scheduleStatus, ScheduleStatus.stopped);
        _assertEventLogged(store, EventType.scheduleStopped);
      },
    );

    testWidgets(
      'Feature 6 (Clinical Injectable): Injection setup and clinic visit log',
      (tester) async {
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
        expect(store.p.regimen, Regimen.injection);

        await _tapText(tester, 'I got my injection');
        expect(store.p.nextInjection, isNotNull);
        _assertEventLogged(store, EventType.clinicVisit);
      },
    );

    // =========================================================================
    // COMPANION CHAT FALLBACK: deterministic FAQ route
    // =========================================================================
    testWidgets(
      'Companion Chat falls back to FAQ when local inference is disabled',
      (tester) async {
        final companionStore = _newStore(
          deviceProfile: const DeviceProfile(
            platform: DevicePlatformKind.other,
            totalMemoryMb: 0,
          ),
        );
        try {
          expect(companionStore.inferenceBackend, LlmBackendType.disabled);
          await _launchAuthenticated(tester, companionStore);
          await _tapBottomNav(tester, 'Gaâmtachi');
          await _tapFeatureTab(tester, 'Chat');
          _expectFeatureTabs(tester);

          final faqTitle = find.descendant(
            of: find.byType(AppBar),
            matching: find.text(tr('Frequently asked questions')),
          );
          expect(faqTitle, findsOneWidget);
          final query = find.byKey(const ValueKey('faq-search-field'));
          expect(query, findsOneWidget);

          final isVietnamese = companionStore.lang == AppLang.vi;
          await tester.enterText(
            query,
            isVietnamese ? 'vài ngày' : 'missed days',
          );
          await tester.pumpAndSettle();

          final question = find.text(
            isVietnamese
                ? 'Tôi bỏ lỡ vài ngày thuốc'
                : 'I missed a few days of my pills',
          );
          expect(question, findsOneWidget);
          await tester.tap(question);
          await tester.pumpAndSettle();
          expect(
            find.textContaining(
              isVietnamese
                  ? 'Nếu bạn đã bỏ lỡ nhiều ngày'
                  : 'If you missed several days, restart taking 1 pill daily',
            ),
            findsOneWidget,
          );

          await _tapNestedChatTab(tester);
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.text(tr('Chat: AI Advisor')),
            ),
            findsOneWidget,
          );
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle(const Duration(milliseconds: 100));
          expect(faqTitle, findsOneWidget);

          expect(companionStore.llm, isNull);
          expect(companionStore.rag, isNull);
          expect(companionStore.modelDownloadStatus, isNull);
          expect(companionStore.modelDownloadError, isNull);
          expect(companionStore.isDownloadingModel, isFalse);
        } finally {
          await companionStore.flush();
          companionStore.dispose();
        }
      },
    );

    // =========================================================================
    // FEATURE 7: Emotional Check-In & Mood Response
    // =========================================================================
    testWidgets(
      'Feature 7 (Mood Check-In): Face emojis represent each emotion and all emotions are selectable',
      (tester) async {
        await _launchAuthenticated(tester, store);
        await _tapBottomNav(tester, 'Check-in');

        const expected = <(String, String, String)>[
          (
            '😣',
            'Rough',
            'Rough days are a lot to carry. I\'m right here with you.',
          ),
          (
            '😔',
            'Low',
            'That sounds like a heavy day, and I\'m glad you stopped by.',
          ),
          ('😐', 'Okay', 'Steady is good. Thanks for checking in with me.'),
          ('🙂', 'Good', 'Glad to hear today is feeling good!'),
          (
            '😄',
            'Great',
            'Love that for you — let\'s celebrate the good energy!',
          ),
        ];

        for (final (emoji, label, _) in expected) {
          expect(find.text(emoji), findsOneWidget);
          expect(find.text(label), findsOneWidget);
        }

        for (final (emoji, _, reply) in expected.reversed) {
          await _tapText(tester, emoji);
          expect(find.text(reply), findsOneWidget);
        }

        await _tapText(tester, 'Done, +2 coins');
        _assertEventLogged(store, EventType.moodCheckedIn);
        final event = store.log.lastWhere(
          (e) => e.type == EventType.moodCheckedIn,
        );
        expect(event.payload, {'mood': 'rough'});
      },
    );

    // =========================================================================
    // FEATURE 8: Account Privacy
    // =========================================================================
    testWidgets('HIV test logging records event in the in-memory ledger', (
      tester,
    ) async {
      await _setupDailyPill(tester, store);
      await _tapText(tester, 'My PrEP: edit, pause or stop');
      await _tapText(tester, 'I had an HIV test');
      await _tapText(tester, 'Save');
      _assertEventLogged(store, EventType.hivTestDone);
    });

    testWidgets(
      'Feature 8 (Localization): Language switching toggles app language',
      (tester) async {
        await _launchAuthenticated(tester, store);
        await _tapBottomNav(tester, 'Settings');
        await _tapText(tester, 'Language');
        expect(find.text('Tiếng Việt'), findsOneWidget);
        await _tapText(tester, 'Tiếng Việt');
        expect(store.lang, AppLang.vi);

        await _tapText(tester, 'English');
        expect(store.lang, AppLang.en);
      },
    );

    // =========================================================================
    // FEATURE 9: Companion Pet Functionality, Customization & Care Mechanics
    // =========================================================================
    testWidgets(
      'Feature 9 (Pet Identity & Privacy): Species selection and health term name rejection',
      (tester) async {
        // GIVEN user navigates to companion settings
        await _launchAuthenticated(tester, store);
        await _tapBottomNav(tester, 'Settings');
        await _tapText(tester, 'Change pet');
        expect(find.text('Your companion'), findsWidgets);

        // AND entering a health word like "PrEP" as the pet's name
        final nameField = find.byWidgetPredicate(
          (w) =>
              w is TextField && w.decoration?.labelText == 'Your pet\'s name',
        );
        expect(nameField, findsOneWidget);
        await tester.enterText(nameField, 'PrEP');
        await tester.pumpAndSettle();

        await _tapText(tester, 'Save');

        // THEN privacy shield rejects health word to protect lock-screen disclosure
        expect(
          find.text(
            'Please pick a name that is not a health word. Your pet\'s name can show on your lock screen.',
          ),
          findsOneWidget,
        );

        // WHEN choosing Kitten species and entering valid name "Bé Miu"
        final scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          await tester.drag(scrollable.first, const Offset(0, 500));
          await tester.pumpAndSettle();
        }
        await _tapText(tester, 'Kitten');
        await tester.enterText(nameField, 'Bé Miu');
        await tester.pumpAndSettle();

        await _tapText(tester, 'Save');

        // THEN pet identity is saved
        expect(store.petSpecies, PetSpecies.cat);
        expect(store.petName, 'Bé Miu');
      },
    );

    testWidgets(
      'Feature 9 (Pet Tone): Firmness setting configures reminder nudges without clinical alteration',
      (tester) async {
        await _launchAuthenticated(tester, store);
        await _tapBottomNav(tester, 'Settings');
        await _tapText(tester, 'Pet settings');
        expect(find.text('Pet settings'), findsWidgets);

        // WHEN selecting Gentle tone
        await _tapText(tester, 'Gentle');
        expect(store.petTone, 'gentle');
        expect(AppStore.followUpsFor(store.petTone), 0);

        // WHEN selecting Strict tone
        await _tapText(tester, 'Strict');
        expect(store.petTone, 'strict');
        expect(AppStore.followUpsFor(store.petTone), 3);

        // WHEN selecting Standard tone
        await _tapText(tester, 'Standard');
        expect(store.petTone, 'standard');
        expect(AppStore.followUpsFor(store.petTone), 2);
      },
    );

    testWidgets(
      'Feature 9 (Pet Room & Wardrobe): Inactive care actions stay hidden and catalog items can be equipped',
      (tester) async {
        await _setupDailyPill(tester, store);

        // WHEN visiting Pet Room
        await _tapBottomNav(tester, 'Gaâmtachi');
        expect(find.text('Gaâmtachi\'s room'), findsOneWidget);
        _expectFeatureTabs(tester);
        await _tapFeatureTab(tester, 'Chat');
        _expectFeatureTabs(tester);
        await _tapFeatureTab(tester, 'Room');
        expect(find.text('Gaâmtachi\'s room'), findsOneWidget);

        // THEN unavailable care actions are not shown
        expect(find.text('Feed'), findsNothing);
        expect(find.text('Play'), findsNothing);
        expect(find.text('Cuddle'), findsNothing);

        // WHEN opening Shop from Pet Room via "Dress up"
        await _tapText(tester, 'Dress up');
        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text('Shop')),
          findsOneWidget,
        );

        // AND verifying shop catalog selection & item price
        final capePrice = shopItem('Cape')!.price;
        store.selectItem('Cape', capePrice);
        await tester.pumpAndSettle();
        expect(store.selectedItem, 'Cape');

        // AND testing wardrobe equipping logic
        // Cannot wear unowned item
        store.wear('Cape', true);
        expect(store.wearing.contains('Cape'), isFalse);

        // Advance dose days to earn coins and purchase item
        for (var i = 0; i < 35; i++) {
          store.advanceToNext(store.p.doseHour, store.p.doseMinute + 5);
          store.logDose();
        }
        store.selectItem('Cape', capePrice);
        final coinsBeforePurchase = store.p.coins;
        final bought = store.buySelected();
        expect(bought, isTrue);
        expect(store.selectedOwned, isTrue);
        expect(store.p.coins, coinsBeforePurchase - capePrice);
        _assertEventLogged(store, EventType.purchaseMade);
        final purchaseEvent = store.log.lastWhere(
          (e) => e.type == EventType.purchaseMade,
        );
        expect(purchaseEvent.payload, {'item': 'Cape', 'price': capePrice});

        // Equipping and taking off outfit updates wearing set
        expect(store.wearing.contains('Cape'), isTrue);
        store.wear('Cape', false);
        expect(store.wearing.contains('Cape'), isFalse);
        store.wear('Cape', true);
        expect(store.wearing.contains('Cape'), isTrue);
      },
    );

    // =========================================================================
    // FEATURE 11: Home-Screen Widget Lifecycle & Display Values
    // =========================================================================
    testWidgets(
      'Feature 11 (Widget): Widget is always on without privacy instructions',
      (tester) async {
        // GIVEN a signed-in user opens Privacy and reminders from Settings
        await _launchAuthenticated(tester, store);
        await _tapBottomNav(tester, 'Settings');
        await _tapText(tester, 'Privacy and reminders');
        expect(find.text('Privacy and reminders'), findsOneWidget);

        // THEN widget is always on, without instructions or a settings switch
        expect(store.widgetEnabled, isTrue);
        expect(find.text('Home-screen widget'), findsNothing);
        expect(find.text('Add the widget'), findsNothing);
        await store.refreshWidget();
        await tester.pumpAndSettle();

        // AND the display record is written
        expect(store.widgetEnabled, isTrue);
        expect(store.widgetMood, 'happy');

        // AND the documented display fields have expected values
        final schemaVersion = await HomeWidget.getWidgetData<int>(
          'widget_schema_version',
        );
        final locale = await HomeWidget.getWidgetData<String>('widget_locale');
        final species = await HomeWidget.getWidgetData<String>(
          'widget_species',
        );
        final mood = await HomeWidget.getWidgetData<String>('widget_mood');
        final phraseId = await HomeWidget.getWidgetData<int>(
          'widget_phrase_id',
        );

        expect(schemaVersion, 1);
        expect(locale, 'en');
        expect(species, 'dog');
        expect(mood, 'happy');
        expect(phraseId, isNotNull);
        expect(phraseId! >= 0 && phraseId <= 2, isTrue);
      },
    );

    testWidgets(
      'Feature 11 (Widget): Mood transitions from happy to waiting when late',
      (tester) async {
        // GIVEN an active daily schedule with widget enabled
        await _setupDailyPill(tester, store);
        await store.setWidgetEnabled(true);
        expect(store.widgetMood, 'happy');

        // WHEN 5 hours elapse past dose time into the waiting window
        store.advanceToNext(20, 0);
        store.advance(const Duration(hours: 5));
        await tester.pumpAndSettle();

        // THEN the home state is waiting and the widget mood reflects this
        expect(store.homeState, HomeState.waiting);
        expect(store.widgetMood, 'waiting');

        // AND the display record mood is updated
        await store.refreshWidget();
        final mood = await HomeWidget.getWidgetData<String>('widget_mood');
        expect(mood, 'waiting');
      },
    );

    testWidgets(
      'Feature 11 (Widget): Mood transitions from waiting to happy when dose taken',
      (tester) async {
        // GIVEN a waiting state with widget enabled
        await _setupDailyPill(tester, store);
        await store.setWidgetEnabled(true);
        store.advanceToNext(20, 0);
        store.advance(const Duration(hours: 5));
        await tester.pumpAndSettle();
        expect(store.widgetMood, 'waiting');

        // WHEN the user logs the dose
        await _tapText(tester, 'I took it');
        expect(find.text('Dose logged, a bit late'), findsOneWidget);

        // THEN mood returns to happy
        expect(store.homeState, HomeState.doseDue);
        expect(store.widgetMood, 'happy');

        // AND the display record is updated
        await store.refreshWidget();
        final mood = await HomeWidget.getWidgetData<String>('widget_mood');
        expect(mood, 'happy');
      },
    );

    testWidgets(
      'Feature 11 (Widget): Mood transitions to waiting when day missed',
      (tester) async {
        // GIVEN an active daily schedule with widget enabled
        await _setupDailyPill(tester, store);
        await store.setWidgetEnabled(true);

        // WHEN a full day is missed
        store.advance(const Duration(hours: 38));
        await tester.pumpAndSettle();

        // THEN home shows day missed and widget mood is waiting
        expect(store.homeState, HomeState.dayMissed);
        expect(store.widgetMood, 'waiting');

        await store.refreshWidget();
        final mood = await HomeWidget.getWidgetData<String>('widget_mood');
        expect(mood, 'waiting');
      },
    );

    testWidgets(
      'Feature 11 (Widget): Mood transitions to waiting when schedule paused',
      (tester) async {
        await _setupDailyPill(tester, store);
        await store.setWidgetEnabled(true);
        expect(store.widgetMood, 'happy');

        // WHEN pausing the schedule
        await _tapText(tester, 'My PrEP: edit, pause or stop');
        await _tapText(tester, 'Pause');
        await _tapText(tester, 'Yes, pause');

        // THEN home shows paused and widget mood is waiting
        expect(find.text('Home: schedule paused'), findsOneWidget);
        expect(store.homeState, HomeState.paused);
        expect(store.widgetMood, 'waiting');

        await store.refreshWidget();
        final mood = await HomeWidget.getWidgetData<String>('widget_mood');
        expect(mood, 'waiting');
      },
    );

    testWidgets(
      'Feature 11 (Widget): Species change updates widget display record',
      (tester) async {
        // GIVEN widget enabled with default dog species
        await _launch(tester, store);
        await _completeOnboarding(tester);
        await _tapText(tester, 'Set up my PrEP');
        await _tapText(tester, 'A pill every day');
        await _tapText(tester, 'Continue');
        await _enterField(tester, 'Pills in the bottle', '30');
        await _tapText(tester, 'Save and start');
        await store.setWidgetEnabled(true);

        var species = await HomeWidget.getWidgetData<String>('widget_species');
        expect(species, 'dog');

        // WHEN changing pet species to cat
        store.setPetSpecies(PetSpecies.cat);
        await tester.pumpAndSettle();

        // THEN display record species is updated
        species = await HomeWidget.getWidgetData<String>('widget_species');
        expect(species, 'cat');
      },
    );

    testWidgets(
      'Feature 11 (Widget): Locale change updates widget display record',
      (tester) async {
        // GIVEN widget enabled with English locale
        await _launch(tester, store);
        await _completeOnboarding(tester);
        await _tapText(tester, 'Set up my PrEP');
        await _tapText(tester, 'A pill every day');
        await _tapText(tester, 'Continue');
        await _enterField(tester, 'Pills in the bottle', '30');
        await _tapText(tester, 'Save and start');
        await store.setWidgetEnabled(true);

        var locale = await HomeWidget.getWidgetData<String>('widget_locale');
        expect(locale, 'en');

        // WHEN changing language to Vietnamese
        store.setLanguage(AppLang.vi);
        await tester.pumpAndSettle();

        // THEN display record locale is updated
        locale = await HomeWidget.getWidgetData<String>('widget_locale');
        expect(locale, 'vi');
      },
    );

    testWidgets(
      'Feature 11 (Widget): Widget remains on when disable is requested',
      (tester) async {
        // GIVEN widget enabled with a valid display record
        await _launch(tester, store);
        await _completeOnboarding(tester);
        await _tapText(tester, 'Set up my PrEP');
        await _tapText(tester, 'A pill every day');
        await _tapText(tester, 'Continue');
        await _enterField(tester, 'Pills in the bottle', '30');
        await _tapText(tester, 'Save and start');
        await store.setWidgetEnabled(true);

        var schemaVersion = await HomeWidget.getWidgetData<int>(
          'widget_schema_version',
        );
        expect(schemaVersion, 1);

        // WHEN disabling is requested through the legacy store API
        await store.setWidgetEnabled(false);
        await tester.pumpAndSettle();

        // THEN the widget remains enabled and its display record remains available
        expect(store.widgetEnabled, isTrue);
        schemaVersion = await HomeWidget.getWidgetData<int>(
          'widget_schema_version',
        );
        expect(schemaVersion, 1);
      },
    );

    testWidgets(
      'Feature 11 (Widget): Display values remain valid after dose and skip activity',
      (tester) async {
        // GIVEN widget enabled and the user has logged doses and skips
        await _setupDailyPill(tester, store);
        await store.setWidgetEnabled(true);
        await _tapText(tester, 'I took it');
        await _tapBottomNav(tester, 'Home');
        await _tapText(tester, 'I skipped');
        await _tapText(tester, 'Done');
        await _tapBottomNav(tester, 'Home');

        // WHEN reading the display record
        final schemaVersion = await HomeWidget.getWidgetData<int>(
          'widget_schema_version',
        );
        final locale = await HomeWidget.getWidgetData<String>('widget_locale');
        final species = await HomeWidget.getWidgetData<String>(
          'widget_species',
        );
        final mood = await HomeWidget.getWidgetData<String>('widget_mood');
        final phraseId = await HomeWidget.getWidgetData<int>(
          'widget_phrase_id',
        );

        // THEN each documented display field has a valid value
        expect(schemaVersion, 1);
        expect(locale, isIn(['en', 'vi']));
        expect(species, isIn(['dog', 'cat']));
        expect(mood, isIn(['happy', 'waiting']));
        expect(phraseId, isNotNull);
        expect(phraseId! >= 0 && phraseId <= 2, isTrue);
      },
    );
  });

  testWidgets('default app requires Google sign-in before onboarding', (
    tester,
  ) async {
    final googleIdentity = FakeIdentity(IdentityKind.google);
    final store = _newStore(googleIdentity: googleIdentity);
    try {
      await _launch(tester, store);

      expect(find.text('Meet Gaâmtachi, your pet companion.'), findsOneWidget);
      expect(store.advisorSignInChoices, [IdentityKind.google]);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Continue with Apple'), findsNothing);
      await _tapText(tester, 'Continue with Google');
      expect(googleIdentity.signIns, 1);
      expect(find.text('Choose your companion'), findsWidgets);
      await _tapText(tester, 'Continue');
      expect(find.text('Home: first day'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    }
  });

  testWidgets('failed Google sign-in cannot advance to onboarding', (
    tester,
  ) async {
    final googleIdentity = FakeIdentity(IdentityKind.google)
      ..failWith = const IdentityFailed('provider failure');
    final store = _newStore(googleIdentity: googleIdentity);
    try {
      await _launch(tester, store);
      await _tapText(tester, 'Continue with Google');

      expect(googleIdentity.signIns, 1);
      expect(find.text('Meet Gaâmtachi, your pet companion.'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Choose your companion'), findsNothing);
      expect(find.text('Home: first day'), findsNothing);
      expect(await store.advisorSignedIn(), isFalse);
    } finally {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    }
  });

  testWidgets('cancelled Google sign-in cannot advance to onboarding', (
    tester,
  ) async {
    final googleIdentity = FakeIdentity(IdentityKind.google)
      ..failWith = const IdentityCancelled();
    final store = _newStore(googleIdentity: googleIdentity);
    try {
      await _launch(tester, store);
      await _tapText(tester, 'Continue with Google');

      expect(googleIdentity.signIns, 1);
      expect(find.text('Meet Gaâmtachi, your pet companion.'), findsOneWidget);
      expect(
        find.text('Sign-in was cancelled. Nothing was changed.'),
        findsOneWidget,
      );
      expect(find.text('Choose your companion'), findsNothing);
      expect(find.text('Home: first day'), findsNothing);
      expect(await store.advisorSignedIn(), isFalse);
    } finally {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    }
  });

  // ===========================================================================
  // ALL REGISTERED ROUTES SMOKE INTEGRITY
  // ===========================================================================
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
        if (route == R.petMemory) {
          expect(find.text('What Gaâmtachi remembers'), findsWidgets);
          expect(
            find.text(
              'Gaâmtachi does not keep notes about what you say. What you type to Gaâmtachi is not saved.',
            ),
            findsOneWidget,
          );
        }
      }
    } finally {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    }
  });
}
