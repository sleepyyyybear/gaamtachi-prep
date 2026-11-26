import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/chat.dart';
import 'package:gaamtachi/ui/screens/faq.dart';

void main() {
  setUp(() => L10n.lang = AppLang.en);

  testWidgets(
    'disabled inference shows FAQs in Chat and keeps AI Advisor available',
    (tester) async {
      var setupAttempts = 0;
      final store = AppStore(
        seedDemo: false,
        deviceProfile: const DeviceProfile(
          platform: DevicePlatformKind.android,
          totalMemoryMb: 4096,
          hasArmDotProd: false,
        ),
        modelManifestJson: '{}',
        installModelBundle: () async => setupAttempts++,
        isModelBundleInstalled: () async {
          setupAttempts++;
          return true;
        },
      );

      await tester.pumpWidget(
        GaamtachiApp(store: store, initialRoute: R.petRoom, webFrame: false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('FAQs'), findsNothing);

      await tester.tap(find.text('Shop'));
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsOneWidget);

      await tester.tap(find.text('Rewards'));
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsOneWidget);

      await tester.tap(find.text('Room'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();

      expect(find.byType(AskScreen), findsOneWidget);
      expect(find.byType(FaqContent), findsOneWidget);
      expect(find.text('Frequently asked questions'), findsOneWidget);
      expect(find.text('AI Advisor'), findsOneWidget);
      expect(find.text('Search questions'), findsOneWidget);
      expect(setupAttempts, 0);

      await tester.tap(find.text('AI Advisor'));
      await tester.pumpAndSettle();
      expect(find.byType(AdvisorChatScreen), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    },
  );

  testWidgets('eligible inference keeps the Chat tab and opens AskScreen', (
    tester,
  ) async {
    final store = AppStore(
      seedDemo: false,
      deviceProfile: const DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 8192,
        hasArmDotProd: true,
      ),
    );

    await tester.pumpWidget(
      GaamtachiApp(store: store, initialRoute: R.petRoom, webFrame: false),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('FAQs'), findsNothing);

    await tester.tap(find.text('Shop'));
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);

    await tester.tap(find.text('Rewards'));
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);

    await tester.tap(find.text('Room'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(WTabs).last,
        matching: find.text('Gaâmtachi'),
      ),
      findsOneWidget,
    );
    expect(find.text('AI Advisor'), findsOneWidget);
    expect(find.byType(AskScreen), findsOneWidget);
    expect(find.byType(FaqContent), findsNothing);
    expect(find.text('Chat: Gaâmtachi'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}
