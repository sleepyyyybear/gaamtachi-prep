import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/help_safety.dart';

Widget _host(AppStore store) {
  L10n.lang = AppLang.en;
  return StoreScope(
    store: store,
    child: const LangScope(
      lang: AppLang.en,
      child: MaterialApp(home: HelpScreen()),
    ),
  );
}

void main() {
  testWidgets('Help screen copy and bubble overflow behavior', (t) async {
    final store = AppStore(seedDemo: false);
    t.view.physicalSize = const Size(320, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(store.dispose);

    await t.pumpWidget(_host(store));

    expect(find.text('Help'), findsOneWidget);
    expect(find.text('Help card'), findsNothing);
    final bubble = find.byType(WBubble);
    final message = find.descendant(
      of: bubble,
      matching: find.text('I\'m here with you. Let\'s find the right help.'),
    );
    expect(t.widget<Text>(message).maxLines, 1);

    final scrollableFinder = find.descendant(
      of: bubble,
      matching: find.byType(Scrollable),
    );
    final scrollable = t.state<ScrollableState>(scrollableFinder);
    expect(scrollable.position.axisDirection, AxisDirection.right);
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    await t.drag(bubble, const Offset(-120, 0));
    await t.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));

    await t.scrollUntilVisible(
      find.text('Check on me tomorrow'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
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
}
