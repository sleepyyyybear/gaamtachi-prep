import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/companion.dart';
import 'package:gaamtachi/domain/pet_name.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

Widget host(AppStore s, Widget child) => StoreScope(
  store: s,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
      routes: {R.home: (_) => const Scaffold(body: Text('Home'))},
    ),
  ),
);

void main() {
  tearDown(() => L10n.petName = L10n.defaultPetName);

  group('the companion in the store', () {
    test('starts as the puppy called Gaâmtachi, not yet chosen', () {
      final s = AppStore(seedDemo: false);
      expect(s.companionChosen, false);
      expect(s.petSpecies, PetSpecies.dog);
      expect(s.petName, 'Gaâmtachi');
    });

    test('saves species and name, and the name reaches tr()', () {
      final s = AppStore(seedDemo: false);
      expect(s.setCompanion(PetSpecies.cat, '  Mít  '), isNull);
      expect(L10n.petName, 'Mít');
      s.setLanguage(AppLang.en);
      expect(s.companionChosen, true);
      expect(s.petSpecies, PetSpecies.cat);
      expect(s.petName, 'Mít');
      expect(tr('How firm should Gaâmtachi be?'), 'How firm should Mít be?');
    });

    test('a refused name saves nothing', () {
      final s = AppStore(seedDemo: false);
      expect(s.setCompanion(PetSpecies.cat, 'a'), PetNameProblem.tooShort);
      expect(s.companionChosen, false);
      expect(s.petName, 'Gaâmtachi');
    });

    test('switching the animal keeps the name', () {
      final s = AppStore(seedDemo: false);
      s.setCompanion(PetSpecies.dog, 'Mít');
      s.setPetSpecies(PetSpecies.cat);
      expect(s.petSpecies, PetSpecies.cat);
      expect(s.petName, 'Mít');
    });

    test('unknown species falls back to the puppy', () {
      expect(PetSpecies.fromId('dragon'), PetSpecies.dog);
      expect(PetSpecies.fromId(null), PetSpecies.dog);
    });

    test('a bad name written by other means never shows', () {
      final s = AppStore(seedDemo: false);
      s.setSetting('petName', 'dit me');
      expect(s.petName, 'Gaâmtachi');
    });
  });

  group('the chooser screen', () {
    testWidgets('first run: pick the kitten, name it, save', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WCompanionPicker(firstRun: true)));
      await t.tap(find.text('Kitten'));
      await t.pump();
      await t.enterText(find.byType(TextField), 'Mít');
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(s.petSpecies, PetSpecies.cat);
      expect(s.petName, 'Mít');
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('a blank name is required before continuing', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WCompanionPicker(firstRun: true)));
      await t.tap(find.text('Continue'));
      await t.pump();
      expect(find.text('Please enter your pet\'s name.'), findsOneWidget);
      expect(s.companionChosen, false);
      expect(find.text('Home'), findsNothing);
    });

    testWidgets('the pet tab uses the chosen name', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WBottomNav(index: 0)));
      expect(find.text('Gaâmtachi'), findsOneWidget);

      s.setCompanion(PetSpecies.dog, 'Mochi');
      await t.pump();

      expect(find.text('Mochi'), findsOneWidget);
      expect(find.text('Gaâmtachi'), findsNothing);
    });

    testWidgets('a refused name shows a message and saves nothing', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(host(s, const WCompanionPicker(firstRun: true)));
      await t.enterText(find.byType(TextField), 'Call 0901234567');
      await t.tap(find.text('Continue'));
      await t.pump();
      expect(
        find.text('A name cannot hold a phone number, email or link.'),
        findsOneWidget,
      );
      expect(s.companionChosen, false);
    });

    testWidgets('in Settings it opens with the current choice', (t) async {
      final s = AppStore(seedDemo: false)..setCompanion(PetSpecies.cat, 'Mít');
      await t.pumpWidget(host(s, const WCompanionPicker()));
      expect(find.text('Mít'), findsOneWidget);
      expect(find.text('Chosen'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });

    testWidgets('both pets draw in every mood', (t) async {
      for (final sp in PetSpecies.values) {
        for (final m in WPetMood.values) {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: WPet(species: sp, mood: m),
              ),
            ),
          );
          expect(t.takeException(), isNull);
        }
      }
    });
  });
}
