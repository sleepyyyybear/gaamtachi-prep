import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('feature tabs have equal sizes and keep labels on one line', (
    t,
  ) async {
    await t.pumpWidget(
      LangScope(
        lang: AppLang.en,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: WTabs(
                  ['Room', 'Chat', 'Shop', 'Rewards'],
                  routes: const [null, null, null, null],
                  icons: const [
                    Icons.home_outlined,
                    Icons.chat_bubble_outline,
                    Icons.storefront_outlined,
                    Icons.card_giftcard,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final buttons = [
      find.byType(FilledButton),
      ...List.generate(3, (i) => find.byType(OutlinedButton).at(i)),
    ];
    final sizes = buttons.map(t.getSize).toList();
    expect(sizes.every((size) => size == sizes.first), isTrue);

    final rewards = t.widget<Text>(find.text('Rewards'));
    expect(rewards.maxLines, 1);
    expect(rewards.softWrap, isFalse);
    expect(rewards.style?.fontSize, 13);
    expect(find.byIcon(Icons.card_giftcard), findsOneWidget);
  });
}
