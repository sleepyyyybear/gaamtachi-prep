import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';

void main() {
  testWidgets('first-run companion setup goes straight to Home', (t) async {
    final store = AppStore(seedDemo: false)..setLanguage(AppLang.en);
    await t.pumpWidget(GaamtachiApp(store: store, initialRoute: R.companion));
    await t.pumpAndSettle();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('Home: first day'), findsOneWidget);
    expect(find.text('What stays on your phone'), findsNothing);
    expect(find.textContaining('How it works:'), findsNothing);
    store.dispose();
  });

  testWidgets('login route opens the existing sign-in screen', (t) async {
    final store = AppStore(seedDemo: false)..setLanguage(AppLang.en);
    await t.pumpWidget(GaamtachiApp(store: store, initialRoute: R.login));
    await t.pump();
    expect(t.takeException(), isNull);
    expect(
      find.text('Sign-in is not available in this build.'),
      findsOneWidget,
    );
    expect(find.text('Continue without signing in'), findsNothing);
    store.dispose();
  });
}
