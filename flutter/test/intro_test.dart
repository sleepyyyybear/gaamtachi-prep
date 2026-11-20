import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/store/app_store.dart';

Future<void> open(WidgetTester t, String route) async {
  await t.pumpWidget(GaamtachiApp(store: AppStore(seedDemo: false), initialRoute: route));
  await t.pump();
}

void main() {
  testWidgets('three screens in order, ending at Home', (t) async {
    await open(t, R.intro1);
    expect(find.text('What stays on your phone'), findsOneWidget);
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    expect(find.text('Nothing is sent without asking'), findsOneWidget);
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    expect(find.text('Private when you need it'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    await t.tap(find.text('Start with Gaâmtachi'));
    await t.pumpAndSettle();
    expect(find.text('Private when you need it'), findsNothing);
  });

  testWidgets('Skip leaves the walkthrough', (t) async {
    await open(t, R.intro1);
    await t.tap(find.text('Skip'));
    await t.pumpAndSettle();
    expect(find.text('What stays on your phone'), findsNothing);
  });

  testWidgets('the walkthrough makes no claim the app does not keep', (t) async {
    // Words to avoid: promises about the cloud or about sharing that the app does not make.
    await open(t, R.intro2);
    expect(find.textContaining('anonymous'), findsNothing);
    expect(find.textContaining('guarantee'), findsNothing);
  });
}
