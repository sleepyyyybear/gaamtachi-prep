import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

class Gate implements AdvisorGateway {
  Gate(this.answer);
  final Future<AdvisorReply> Function() answer;
  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) => answer();
}

AppStore store(Gate g) {
  final s = AppStore(
    seedDemo: false,
    advisor: g,
    start: DateTime(2026, 10, 23, 20, 5),
  );
  s.setConsent('advisor', true);
  return s;
}

Gate good() => Gate(
  () async => const AdvisorReply('Take it with water.', 'WHO guideline · 2025'),
);
Gate down() => Gate(() async => throw const AdvisorUnavailable('offline'));

void main() {
  setUp(() => L10n.lang = AppLang.en);

  test('can rate only after a real answer', () async {
    final s = store(good());
    expect(s.advisorCanRate, isFalse);
    await s.sendAdvisor('Can I take it with food?');
    expect(s.advisorCanRate, isTrue);
  });

  test('no rating after an error', () async {
    final s = store(down());
    await s.sendAdvisor('Can I take it with food?');
    expect(s.advisorCanRate, isFalse);
  });

  test('no rating after the gateway routes to Help', () async {
    final s = store(
      Gate(
        () async => const AdvisorReply('', '', route: 'help', topic: 'crisis'),
      ),
    );
    await s.sendAdvisor('I want to kill myself');
    expect(s.advisorCanRate, isFalse);
  });

  test('a rating keeps only the yes or no', () async {
    final s = store(good());
    await s.sendAdvisor('Can I take it with food?');
    s.rateAdvisor(true);
    final e = s.log.last;
    expect(e.type, EventType.adviceRated);
    expect(e.payload, {'helped': true});
    expect(s.advisorCanRate, isFalse);
    expect(s.advisorThanks, isTrue);
  });

  test('rating twice does nothing the second time', () async {
    final s = store(good());
    await s.sendAdvisor('Can I take it with food?');
    s.rateAdvisor(true);
    final n = s.log.length;
    s.rateAdvisor(false);
    expect(s.log.length, n);
  });

  test('asking again clears the thanks and waits for a new answer', () async {
    final s = store(good());
    await s.sendAdvisor('Can I take it with food?');
    s.rateAdvisor(false);
    final p = s.sendAdvisor('And with alcohol?');
    expect(s.advisorThanks, isFalse);
    expect(s.advisorCanRate, isFalse);
    await p;
    expect(s.advisorCanRate, isTrue);
  });

  test('counts', () async {
    final s = store(good());
    for (final helped in [true, false, true]) {
      await s.sendAdvisor('Question number ${helped ? 'a' : 'b'}?');
      s.rateAdvisor(helped);
    }
    expect(s.advisorRated, 3);
    expect(s.advisorHelped, 2);
  });

  test(
    'a rating does not change the coins, the streak or the clinical state',
    () async {
      final s = store(good());
      final coins = s.coins, streak = s.streak;
      await s.sendAdvisor('Can I take it with food?');
      s.rateAdvisor(true);
      expect(s.coins, coins);
      expect(s.streak, streak);
    },
  );

  test('ratings are not tagged as clinical', () {
    expect(defaultTag(EventType.adviceRated), EventTag.journal);
  });

  testWidgets('buttons show after an answer, then thanks', (t) async {
    final s = store(good());
    await s.sendAdvisor('Can I take it with food?');
    await t.pumpWidget(
      StoreScope(
        store: s,
        child: const LangScope(
          lang: AppLang.en,
          child: MaterialApp(home: Scaffold(body: WAdvisorFeedback())),
        ),
      ),
    );
    expect(find.text('That helped'), findsOneWidget);
    expect(find.text('Not helpful'), findsOneWidget);
    await t.tap(find.text('That helped'));
    await t.pump();
    expect(find.text('Thanks for telling me.'), findsOneWidget);
    expect(find.text('That helped'), findsNothing);
  });

  testWidgets('nothing shows before any answer', (t) async {
    final s = store(good());
    await t.pumpWidget(
      StoreScope(
        store: s,
        child: const LangScope(
          lang: AppLang.en,
          child: MaterialApp(home: Scaffold(body: WAdvisorFeedback())),
        ),
      ),
    );
    expect(find.text('That helped'), findsNothing);
  });
}
