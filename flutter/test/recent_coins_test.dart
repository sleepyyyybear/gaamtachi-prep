import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/projection.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

Widget host(AppStore s, {AppLang lang = AppLang.en}) => StoreScope(
      store: s,
      child: LangScope(
        lang: lang,
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WRecentCoins()))),
      ),
    );

void main() {
  test('nothing earned, nothing listed', () {
    final s = AppStore(seedDemo: false);
    expect(s.recentCoins, isEmpty);
  });

  test('earnings are listed newest first, with the amounts that were really added', () {
    final s = AppStore(); // demo: daily dose at 20:00, now 20:05
    final before = s.coins;
    s.logDose();
    s.readCard();
    final r = s.recentCoins;
    expect(r.first.label, 'Learning card');
    expect(r[1].label, 'Right on time');
    expect(r.map((c) => c.coins).fold<int>(0, (a, b) => a + b), s.coins - before);
  });

  test('a card read twice in a day is paid once and listed once', () {
    final s = AppStore();
    s.readCard();
    s.readCard();
    expect(s.recentCoins.where((c) => c.label == 'Learning card'), hasLength(1));
  });

  test('only the last five show', () {
    final s = AppStore();
    s.logDose();
    s.readCard();
    s.moodCheckIn('okay');
    expect(s.recentCoins.length, lessThanOrEqualTo(5));
  });

  test('spending does not appear as earning', () {
    final s = AppStore();
    s.logDose();
    final n = s.recentCoins.length;
    s.selectItem('Scarf', 30);
    expect(s.buySelected(), isTrue);
    expect(s.recentCoins.length, n);
  });

  test('the list is rebuilt from the log, so a restart shows the same', () {
    final s = AppStore();
    s.logDose();
    s.readCard();
    final again = Projection.replay(s.log, engine: s.engine, game: s.game);
    expect(again.coinLog.map((c) => '${c.label}${c.coins}').toList(),
        s.p.coinLog.map((c) => '${c.label}${c.coins}').toList());
  });

  testWidgets('shows the rows, in Vietnamese too', (t) async {
    final s = AppStore();
    s.logDose();
    await t.pumpWidget(host(s));
    expect(find.text('Right on time'), findsOneWidget);
    expect(find.text('+10'), findsOneWidget);
    s.setLanguage(AppLang.vi);
    await t.pumpWidget(host(s, lang: AppLang.vi));
    expect(find.text('Đúng giờ'), findsOneWidget);
    s.setLanguage(AppLang.en);
  });

  testWidgets('empty state says what to do', (t) async {
    await t.pumpWidget(host(AppStore(seedDemo: false)));
    expect(find.textContaining('Your first coins come with your first dose'), findsOneWidget);
  });
}
