import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/app/theme.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/mission.dart';

Brightness _appBrightness(WidgetTester tester, Finder screen) =>
    Theme.of(tester.element(screen)).brightness;

void main() {
  testWidgets(
    'selection updates immediately and System follows device brightness',
    (tester) async {
      final dispatcher = tester.platformDispatcher;
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);

      final store = AppStore(seedDemo: false);
      await tester.pumpWidget(
        GaamtachiApp(store: store, initialRoute: R.appearance, webFrame: false),
      );
      await tester.pumpAndSettle();

      expect(
        _appBrightness(tester, find.byType(WAppearancePicker)),
        Brightness.dark,
      );

      await tester.tap(find.text('Light'));
      await tester.pumpAndSettle();
      expect(store.appearanceMode, AppearanceMode.light);
      expect(
        _appBrightness(tester, find.byType(WAppearancePicker)),
        Brightness.light,
      );

      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();
      expect(
        _appBrightness(tester, find.byType(WAppearancePicker)),
        Brightness.dark,
      );

      dispatcher.platformBrightnessTestValue = Brightness.light;
      await tester.pumpAndSettle();
      expect(
        _appBrightness(tester, find.byType(WAppearancePicker)),
        Brightness.light,
      );
    },
  );

  testWidgets('mission screens inherit the selected global theme', (
    tester,
  ) async {
    final store = AppStore(seedDemo: false)
      ..setAppearanceMode(AppearanceMode.light);
    await tester.pumpWidget(
      GaamtachiApp(store: store, initialRoute: R.mission, webFrame: false),
    );
    await tester.pumpAndSettle();

    expect(
      _appBrightness(tester, find.byType(MissionScreen)),
      Brightness.light,
    );

    store.setAppearanceMode(AppearanceMode.dark);
    await tester.pumpAndSettle();
    expect(_appBrightness(tester, find.byType(MissionScreen)), Brightness.dark);
  });

  testWidgets(
    'semantic warning surfaces and text stay legible in both themes',
    (tester) async {
      for (final dark in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Theme(
              data: buildTheme(dark: dark),
              child: const Scaffold(
                body: WNote('A status message.', tone: 'warn'),
              ),
            ),
          ),
        );

        final container = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(WNote),
                matching: find.byType(Container),
              )
              .first,
        );
        final decoration = container.decoration! as BoxDecoration;
        final text = tester.widget<Text>(find.text('A status message.'));

        expect(decoration.color, dark ? WColors.darkWarn : WColors.warn);
        expect(text.style?.color, dark ? WColors.darkInk : WColors.ink);
      }
    },
  );
}
