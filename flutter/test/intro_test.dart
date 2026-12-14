import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/pet.dart';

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

  testWidgets('login shows the bilingual companion sign-in screen', (t) async {
    final store = AppStore(seedDemo: false)..setLanguage(AppLang.en);
    await t.pumpWidget(GaamtachiApp(store: store, initialRoute: R.login));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Meet your companion'), findsOneWidget);
    expect(
      find.text(
        'A puppy or a kitten will keep you company every day. No real name, phone number or password needed.',
      ),
      findsOneWidget,
    );
    expect(find.byType(WPet), findsNWidgets(2));
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Tiếng Việt'), findsOneWidget);
    expect(find.text('Continue without signing in'), findsNothing);
    expect(
      find.text('Signing only lets your backup live in your own'),
      findsNothing,
    );
    await t.tap(find.text('Tiếng Việt'));
    await t.pumpAndSettle();
    expect(find.text('Gặp người bạn đồng hành của bạn'), findsOneWidget);
    store.dispose();
  });
}
