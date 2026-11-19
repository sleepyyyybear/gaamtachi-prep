import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/services/pin_guard.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

final t0 = DateTime(2026, 10, 26, 10);

AppStore make({DateTime Function()? clock, MemoryPinStorage? mem}) {
  final m = mem ?? MemoryPinStorage();
  return AppStore(
    seedDemo: false,
    start: t0,
    clock: clock ?? () => t0,
    pin: PinGuard(m, iterations: 10),
    petPin: PinGuard(m, iterations: 10, prefix: 'petpin'),
  );
}

Future<AppStore> withPins() async {
  final s = make();
  await s.setPin('2580', '2580');
  expect(await s.setPetPin('2580', '1357', '1357'), isNull);
  return s;
}

void main() {
  group('pet-only PIN', () {
    test('needs the main PIN first and must be different', () async {
      final s = make();
      expect(await s.setPetPin('2580', '1357', '1357'), isNotNull); // no main PIN yet
      await s.setPin('2580', '2580');
      expect(await s.setPetPin('0001', '1357', '1357'), isNotNull); // wrong main PIN
      expect(await s.setPetPin('2580', '2580', '2580'), isNotNull); // same as main
      expect(await s.setPetPin('2580', '1357', '1358'), isNotNull); // repeat differs
      expect(await s.setPetPin('2580', '1111', '1111'), isNotNull); // too easy
      expect(s.petPinOn, isFalse);
      expect(await s.setPetPin('2580', '1357', '1357'), isNull);
      expect(s.petPinOn, isTrue);
    });

    test('the main PIN cannot be changed to the pet-only one', () async {
      final s = await withPins();
      expect(await s.changePin('2580', '1357', '1357'), isNotNull);
    });

    test('turning off the main PIN turns off the pet-only one too', () async {
      final s = await withPins();
      expect(await s.turnOffPin('2580'), isNull);
      expect(s.petPinOn, isFalse);
      expect(await s.petPinGuard.hasPin, isFalse);
    });

    test('turn off the pet-only PIN alone', () async {
      final s = await withPins();
      expect(await s.turnOffPetPin('0001'), isNotNull);
      expect(await s.turnOffPetPin('2580'), isNull);
      expect(s.petPinOn, isFalse);
      expect(s.pinOn, isTrue);
    });

    test('the pet-only PIN is not stored as written, and never reaches the log', () async {
      final mem = MemoryPinStorage();
      final s = make(mem: mem);
      await s.setPin('2580', '2580');
      await s.setPetPin('2580', '1357', '1357');
      expect(mem.data.values.any((v) => v.contains('1357')), isFalse);
      expect(s.log.map((e) => e.payload.toString()).any((x) => x.contains('1357')), isFalse);
    });
  });

  group('entering the PINs', () {
    test('the pet-only PIN opens the pet room, not the app', () async {
      final s = await withPins();
      s.lockNow();
      expect(await s.unlock('1357'), isNull); // no message that gives it away
      expect(s.locked, isFalse);
      expect(s.petOnly, isTrue);
    });

    test('the main PIN opens the app', () async {
      final s = await withPins();
      s.lockNow();
      expect(await s.unlock('2580'), isNull);
      expect(s.locked, isFalse);
      expect(s.petOnly, isFalse);
    });

    test('a wrong PIN is wrong for both', () async {
      final s = await withPins();
      s.lockNow();
      expect(await s.unlock('0001'), isNotNull);
      expect(s.locked, isTrue);
      expect(s.petOnly, isFalse);
    });

    test('from the pet room, leaving asks for the main PIN', () async {
      final s = await withPins();
      s.lockNow();
      await s.unlock('1357');
      s.leavePetOnly();
      expect(s.locked, isTrue);
      expect(s.petOnly, isFalse);
      await s.unlock('2580');
      expect(s.petOnly, isFalse);
    });

    test('coming back after a while from the pet room asks for a PIN again', () async {
      var now = t0;
      final s = make(clock: () => now);
      await s.setPin('2580', '2580');
      s.enterPetOnly();
      s.onLeftApp();
      now = now.add(const Duration(minutes: 2));
      s.onBackInApp();
      expect(s.locked, isTrue);
      expect(s.petOnly, isFalse);
    });

    test('wrong tries still slow things down, and the wait blocks the pet-only PIN too', () async {
      final s = await withPins();
      s.lockNow();
      for (var i = 0; i < 5; i++) {
        await s.unlock('0001');
      }
      final during = await s.unlock('1357');
      expect(during, isNotNull);
      expect(s.petOnly, isFalse);
    });

    test('opens locked at start when there is a PIN', () async {
      final mem = MemoryPinStorage();
      final a = make(mem: mem);
      await a.setPin('2580', '2580');
      await a.setPetPin('2580', '1357', '1357');
      final b = make(mem: mem); // a new start
      await b.loadPin();
      expect(b.locked, isTrue);
      expect(b.petPinOn, isTrue);
    });
  });

  group('hide the health screens', () {
    test('without a PIN: pet only, and leaving is free', () {
      final s = make();
      s.enterPetOnly();
      expect(s.petOnly, isTrue);
      s.leavePetOnly();
      expect(s.petOnly, isFalse);
      expect(s.locked, isFalse);
    });

    test('forgot PIN also clears the pet-only mode and PIN', () async {
      final s = await withPins();
      s.enterPetOnly();
      s.eraseThisPhone();
      expect(s.petOnly, isFalse);
      expect(s.petPinOn, isFalse);
    });
  });

  group('the room', () {
    testWidgets('shows the pet and nothing about health, writes nothing', (t) async {
      final s = make();
      s.enterPetOnly();
      final n = s.log.length;
      await t.pumpWidget(StoreScope(
        store: s,
        child: const LangScope(lang: AppLang.en, child: MaterialApp(home: WPetOnlyRoom())),
      ));
      await t.pump();
      for (final word in ['dose', 'PrEP', 'clinic', 'HIV', 'schedule', 'pills', 'Help']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }
      await t.tap(find.text('Feed'));
      await t.pump();
      expect(find.text('Yum! Thank you.'), findsOneWidget);
      expect(s.log.length, n);
    });

    testWidgets('Unlock leaves the room', (t) async {
      final s = make();
      s.enterPetOnly();
      await t.pumpWidget(StoreScope(
        store: s,
        child: const LangScope(lang: AppLang.en, child: MaterialApp(home: WPetOnlyRoom())),
      ));
      await t.pump();
      await t.tap(find.text('Unlock'));
      await t.pump();
      expect(s.petOnly, isFalse);
    });
  });
}
