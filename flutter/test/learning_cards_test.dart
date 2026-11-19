import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/learning_cards.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

Widget host(AppStore s) => StoreScope(
      store: s,
      child: LangScope(
        lang: AppLang.en,
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WLearningCard()))),
      ),
    );

void main() {
  group('content', () {
    test('ids are unique and every card has all its text', () {
      expect(kLearningCards.map((c) => c.id).toSet().length, kLearningCards.length);
      for (final c in kLearningCards) {
        expect(c.topic.isNotEmpty && c.title.isNotEmpty && c.body.isNotEmpty, isTrue, reason: c.id);
      }
    });

    test('all wording is a draft until a clinician flips it (and fills in the source)', () {
      for (final c in kLearningCards) {
        expect(c.reviewed, isFalse, reason: c.id);
        expect(c.source, isNull, reason: c.id);
      }
    });

    test('a reviewed card must have a source', () {
      for (final c in kLearningCards.where((c) => c.reviewed)) {
        expect(c.source, isNotNull, reason: c.id);
      }
    });

    test('cards are short', () {
      for (final c in kLearningCards) {
        expect(c.body.length, lessThan(320), reason: c.id);
      }
    });

    test('no card gives a number of hours, doses or days as medical advice', () {
      for (final c in kLearningCards) {
        expect(RegExp(r'\d').hasMatch(c.body), isFalse, reason: c.id);
      }
    });
  });

  group('store', () {
    test('prototype shows drafts; a release build shows none until reviewed', () {
      expect(AppStore().learningCards, isNotEmpty);
      final release = AppStore(seedDemo: false);
      expect(release.learningCards, isEmpty);
      expect(release.todaysCard, isNull);
    });

    test('reading with no card does nothing', () {
      final s = AppStore(seedDemo: false);
      final n = s.log.length;
      s.readCard();
      expect(s.log.length, n);
    });

    test('today has one card, and another card steps on, wrapping around', () {
      final s = AppStore();
      final first = s.todaysCard!.id;
      final seen = <String>{first};
      for (var i = 0; i < s.learningCards.length; i++) {
        s.nextCard();
        seen.add(s.todaysCard!.id);
      }
      expect(seen.length, s.learningCards.length);
      expect(s.todaysCard!.id, first); // full circle
    });

    test('the card changes with the day', () {
      var now = DateTime(2026, 10, 27, 9);
      final s = AppStore(clock: () => now);
      final a = s.todaysCard!.id;
      now = now.add(const Duration(days: 1));
      expect(s.todaysCard!.id, isNot(a));
    });

    test('reading records which card, and nothing else', () {
      final s = AppStore();
      final id = s.todaysCard!.id;
      s.readCard();
      final e = s.log.last;
      expect(e.type, EventType.learningCardRead);
      expect(e.payload, {'card': id});
    });

    test('coins once a day, and the button knows', () {
      final s = AppStore();
      expect(s.cardPaysToday, isTrue);
      final before = s.coins;
      s.readCard();
      expect(s.coins, before + s.cardCoins);
      expect(s.cardPaysToday, isFalse);
      s.nextCard();
      s.readCard();
      expect(s.coins, before + s.cardCoins); // no second payment today
    });
  });

  group('screen', () {
    testWidgets('shows the card and the draft note in the prototype', (t) async {
      final s = AppStore();
      await t.pumpWidget(host(s));
      expect(find.text(s.todaysCard!.title), findsOneWidget);
      expect(find.text('Wording for clinician review.'), findsOneWidget);
      expect(find.textContaining('+${s.cardCoins} coins'), findsOneWidget);
    });

    testWidgets('Another card changes what is shown', (t) async {
      final s = AppStore();
      await t.pumpWidget(host(s));
      final before = s.todaysCard!.title;
      await t.tap(find.text('Another card'));
      await t.pump();
      expect(find.text(before), findsNothing);
    });

    testWidgets('after reading, the button no longer promises coins', (t) async {
      final s = AppStore();
      s.readCard();
      await t.pumpWidget(host(s));
      expect(find.textContaining('coins'), findsNothing);
      expect(find.text('Got it'), findsOneWidget);
    });

    testWidgets('a release build with no reviewed cards says so', (t) async {
      await t.pumpWidget(host(AppStore(seedDemo: false)));
      expect(find.text('No cards right now. Check back soon.'), findsOneWidget);
      expect(find.textContaining('Got it'), findsNothing);
    });
  });
}
