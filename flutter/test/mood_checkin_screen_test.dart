import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/dose_flow.dart';

Widget _host(AppStore s) {
  L10n.lang = AppLang.en;
  return StoreScope(
    store: s,
    child: LangScope(
      lang: AppLang.en,
      child: MaterialApp(
        routes: {R.home: (_) => const SizedBox.shrink()},
        home: const CheckinScreen(),
      ),
    ),
  );
}

void main() {
  testWidgets('displays face emojis for all emotions and allows selecting any', (t) async {
    final s = AppStore(seedDemo: false);
    await t.pumpWidget(_host(s));
    expect(
      find.text('Only your mood is saved. Words you type are thrown away once I\'ve understood them.'),
      findsNothing,
    );

    for (final emoji in ['😣', '😔', '😐', '🙂', '😄']) {
      expect(find.text(emoji), findsOneWidget);
    }
    for (final label in ['Rough', 'Low', 'Okay', 'Good', 'Great']) {
      expect(find.text(label), findsOneWidget);
    }

    await t.tap(find.text('😣'));
    await t.pump();
    expect(find.text('Rough days are a lot to carry. I\'m right here with you.'), findsOneWidget);

    await t.tap(find.text('😔'));
    await t.pump();
    expect(find.text('That sounds like a heavy day, and I\'m glad you stopped by.'), findsOneWidget);

    await t.tap(find.text('🙂'));
    await t.pump();
    expect(find.text('Glad to hear today is feeling good!'), findsOneWidget);

    await t.tap(find.text('😄'));
    await t.pump();
    expect(find.text('Love that for you — let\'s celebrate the good energy!'), findsOneWidget);

    final doneBtn = find.text('Done, +2 coins');
    await t.scrollUntilVisible(
      doneBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.tap(doneBtn);
    await t.pumpAndSettle();

    final events = s.log.where((e) => e.type == EventType.moodCheckedIn).toList();
    expect(events, hasLength(1));
    expect(events.single.payload['mood'], 'great');
  });
}
