import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/app/theme.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/web_frame.dart';
import 'package:gaamtachi/ui/wire_index.dart';

final _testNow = DateTime(2026, 10, 23, 20, 5);

AppStore _newStore({bool seedDemo = false}) =>
    AppStore(seedDemo: seedDemo, start: _testNow, clock: () => _testNow);

Future<void> _setViewport(WidgetTester tester, double width, double height) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpAndSettle(const Duration(milliseconds: 50));
}

Future<void> _launchWeb(
  WidgetTester tester,
  AppStore store, {
  String route = R.index,
  bool webFrame = true,
  double width = 1280,
  double height = 800,
}) async {
  await _setViewport(tester, width, height);
  await tester.pumpWidget(
    GaamtachiApp(
      store: store,
      initialRoute: route,
      webFrame: webFrame,
    ),
  );
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  if (finder.evaluate().isEmpty) {
    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      try {
        await tester.scrollUntilVisible(finder.first, 100, scrollable: scrollables.first);
      } catch (_) {}
    }
  }
  final target = find.text(text).first;
  expect(target, findsOneWidget, reason: 'Missing tappable text: $text');
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle(const Duration(milliseconds: 100));
  expect(tester.takeException(), isNull);
}

Future<void> _enterField(
  WidgetTester tester,
  String label,
  String value,
) async {
  final finder = find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );
  if (finder.evaluate().isEmpty) {
    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      try {
        await tester.scrollUntilVisible(finder.first, 100, scrollable: scrollables.first);
      } catch (_) {}
    }
  }
  expect(finder, findsOneWidget, reason: 'Missing text field: $label');
  await tester.ensureVisible(finder);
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    L10n.lang = AppLang.en;
    L10n.petName = L10n.defaultPetName;
  });

  group('web UI responsive layout & viewport adaptation', () {
    late AppStore store;

    setUp(() {
      store = _newStore(seedDemo: true);
    });

    tearDown(() async {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    });

    testWidgets('desktop widescreen clamps app content to maxWidth with background', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.home, width: 1440, height: 900);

      expect(find.text('Home: dose due'), findsOneWidget);

      // Verify that the centered content column is bounded by maxWidth (480)
      final sizedBoxes = tester.widgetList<SizedBox>(
        find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == WWebFrame.maxWidth,
        ),
      );
      expect(sizedBoxes, isNotEmpty);

      // Verify gutter background uses mint in light mode
      final coloredBoxFinder = find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == WColors.mint,
      );
      expect(coloredBoxFinder, findsOneWidget);
    });

    testWidgets('tablet viewport clamps app content to maxWidth', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.home, width: 768, height: 1024);

      expect(find.text('Home: dose due'), findsOneWidget);
      final sizedBoxes = tester.widgetList<SizedBox>(
        find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == WWebFrame.maxWidth,
        ),
      );
      expect(sizedBoxes, isNotEmpty);
    });

    testWidgets('mobile browser viewport does not clamp or letterbox content', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.home, width: 390, height: 844);

      expect(find.text('Home: dose due'), findsOneWidget);

      // On screens <= 480px, no SizedBox with width 480 is inserted
      final sizedBoxes = tester.widgetList<SizedBox>(
        find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == WWebFrame.maxWidth,
        ),
      );
      expect(sizedBoxes, isEmpty);
    });

    testWidgets('dynamic window resizing adapts layout without exceptions', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.home, width: 1440, height: 900);
      expect(find.text('Home: dose due'), findsOneWidget);

      // Resize to tablet
      await _setViewport(tester, 800, 900);
      expect(find.text('Home: dose due'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Resize to phone
      await _setViewport(tester, 375, 812);
      expect(find.text('Home: dose due'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Resize back to wide desktop
      await _setViewport(tester, 1280, 800);
      expect(find.text('Home: dose due'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('web WireIndex screen (prototype screen browser)', () {
    late AppStore store;

    setUp(() {
      store = _newStore(seedDemo: true);
    });

    tearDown(() async {
      await store.flush();
      store.dispose();
      L10n.lang = AppLang.en;
      L10n.petName = L10n.defaultPetName;
    });

    testWidgets('renders all screen categories on initial web route', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.index);

      expect(find.byType(WireIndexScreen), findsOneWidget);
      expect(find.text('All screens (72)'), findsOneWidget);

      // Verify category headers
      expect(find.text('ONBOARDING SETUP'), findsOneWidget);
      expect(find.text('HOME STATES'), findsOneWidget);
      expect(find.text('DOSE FLOW'), findsOneWidget);
    });

    testWidgets('jumps directly to selected screen and navigates back', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.index);

      // Tap 'Welcome' in onboarding section
      await _tapText(tester, 'Welcome');
      expect(find.text('Take your PrEP on time, with a friend.'), findsOneWidget);

      // Navigate back to index
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('All screens (72)'), findsOneWidget);

      // Tap 'Home: dose due'
      await _tapText(tester, 'Home: dose due');
      expect(find.text('Home: dose due'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('All screens (72)'), findsOneWidget);
    });

    testWidgets('reset demo button resets store and routes to home', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(tester, store, route: R.index);

      await _tapText(tester, 'Start the demo over');
      expect(find.text('Home: dose due'), findsOneWidget);
      expect(store.coins, greaterThanOrEqualTo(0));
    });
  });

  group('full web user journey in responsive frame', () {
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

    testWidgets('onboarding, daily dose setup, logging, check-in, and camouflage', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      await _launchWeb(
        tester,
        store,
        route: R.main,
        width: 1280,
        height: 800,
      );

      // Onboarding inside web frame
      await _tapText(tester, 'Continue without signing in');
      await _tapText(tester, 'Continue');
      await _tapText(tester, 'Next');
      await _tapText(tester, 'Next');
      await _tapText(tester, 'Start with Gaâmtachi');
      expect(find.text('Home: first day'), findsOneWidget);

      // Daily dose setup
      await _tapText(tester, 'Set up my PrEP');
      await _tapText(tester, 'A pill every day');
      await _tapText(tester, 'Continue');
      await _enterField(tester, 'Pills in the bottle', '30');
      await _tapText(tester, 'Save and start');

      expect(find.text('Home: dose due'), findsOneWidget);
      expect(store.pillsLeft, 30);

      // Log dose
      await _tapText(tester, 'I took it');
      expect(find.text('Dose logged'), findsOneWidget);
      await _tapText(tester, 'Mood check-in');
      expect(find.text('Mood check-in'), findsOneWidget);
      await _tapText(tester, 'Done, +2 coins');

      expect(store.pillsLeft, 29);
      expect(
        store.log.any((event) => event.type == EventType.doseTaken),
        isTrue,
      );
      expect(
        store.log.any((event) => event.type == EventType.moodCheckedIn),
        isTrue,
      );

      // Bottom nav navigation
      await _tapBottomNav(tester, 'Gaâmtachi');
      expect(find.text('Gaâmtachi\'s room'), findsOneWidget);

      await _tapBottomNav(tester, 'Settings');
      expect(find.text('Settings'), findsWidgets);

      await _tapBottomNav(tester, 'Home');
      expect(find.text('Home: dose due'), findsOneWidget);

      // Camouflage test inside web frame
      await _tapText(tester, 'Hide the health screens');
      expect(find.text('Feed'), findsOneWidget);
      await _tapText(tester, 'Unlock');
      expect(find.text('Home: dose due'), findsOneWidget);
    });
  });
}
