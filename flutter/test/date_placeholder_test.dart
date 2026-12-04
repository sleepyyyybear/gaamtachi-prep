import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/screens/home_states.dart';

Widget host(AppStore store, Widget child) => StoreScope(
  store: store,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(home: Scaffold(body: child)),
  ),
);

void main() {
  setUp(() => L10n.lang = AppLang.en);

  test('missing schedule dates use readable text instead of placeholders', () {
    final store = AppStore(seedDemo: false);

    expect(store.nextInjection, 'Not recorded');
    expect(store.pausedSince, 'Not recorded');
  });

  test('missing date text follows the selected language', () {
    final store = AppStore(seedDemo: false)..setLanguage(AppLang.vi);

    expect(store.nextInjection, 'Chưa ghi nhận');
    expect(store.pausedSince, 'Chưa ghi nhận');
    expect(store.nextTestReminderText, 'Chưa lên lịch');
  });

  testWidgets('2-1-1 home shows the calculated next HIV test date', (t) async {
    final store = AppStore(seedDemo: false, start: DateTime(2026, 10, 23, 20))
      ..drafts['testReminder'] = '1';
    store.startEvent();

    await t.pumpWidget(host(store, const HomeEventScreen()));

    expect(find.text('12 pills left · next HIV test: Jan 21'), findsOneWidget);
    expect(find.textContaining('[DATE]'), findsNothing);
  });

  testWidgets('2-1-1 home explains when no test reminder is scheduled', (
    t,
  ) async {
    final store = AppStore(seedDemo: false)..drafts['testReminder'] = '0';
    store.startEvent();

    await t.pumpWidget(host(store, const HomeEventScreen()));

    expect(
      find.text('12 pills left · next HIV test: Not scheduled'),
      findsOneWidget,
    );
    expect(find.textContaining('[DATE]'), findsNothing);
  });
}
