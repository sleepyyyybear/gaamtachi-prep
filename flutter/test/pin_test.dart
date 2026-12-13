import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/pin_guard.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

final t0 = DateTime(2026, 10, 26, 10);

PinGuard guard([MemoryPinStorage? m]) => PinGuard(m ?? MemoryPinStorage(), iterations: 10);

void main() {
  group('PIN rules', () {
    test('4 to 6 digits, not too easy', () {
      expect(PinGuard.problem('2580'), isNull);
      expect(PinGuard.problem('258013'), isNull);
      expect(PinGuard.problem('123'), isNotNull);
      expect(PinGuard.problem('1234567'), isNotNull);
      expect(PinGuard.problem('12a4'), isNotNull);
      expect(PinGuard.problem(''), isNotNull);
      expect(PinGuard.problem('0000'), isNotNull);
      expect(PinGuard.problem('1234'), isNotNull);
      expect(PinGuard.problem('4321'), isNotNull);
      expect(PinGuard.problem('6789'), isNotNull);
    });
  });

  group('guard', () {
    test('right PIN opens, wrong does not', () async {
      final g = guard();
      expect(await g.hasPin, isFalse);
      await g.setPin('2580');
      expect(await g.hasPin, isTrue);
      expect((await g.check('2580', t0)).ok, isTrue);
      expect((await g.check('2581', t0)).outcome, PinOutcome.wrong);
    });

    test('the PIN itself is not stored', () async {
      final m = MemoryPinStorage();
      await guard(m).setPin('2580');
      for (final v in m.data.values) {
        expect(v.contains('2580'), isFalse);
      }
    });

    test('same PIN, different salt, different hash', () async {
      final a = MemoryPinStorage(), b = MemoryPinStorage();
      await guard(a).setPin('2580');
      await guard(b).setPin('2580');
      expect(a.data['pin.hash'], isNot(b.data['pin.hash']));
    });

    test('tries left count down, then it makes the person wait', () async {
      final g = guard();
      await g.setPin('2580');
      for (var i = 4; i >= 1; i--) {
        final r = await g.check('0001', t0);
        expect(r.outcome, PinOutcome.wrong);
        expect(r.triesLeft, i);
      }
      final fifth = await g.check('0001', t0);
      expect(fifth.outcome, PinOutcome.waiting);
      expect(fifth.waitLeft, const Duration(seconds: 30));
    });

    test('during the wait even the right PIN is refused, and it does not count', () async {
      final g = guard();
      await g.setPin('2580');
      for (var i = 0; i < 5; i++) {
        await g.check('0001', t0);
      }
      final during = await g.check('2580', t0.add(const Duration(seconds: 10)));
      expect(during.outcome, PinOutcome.waiting);
      expect(during.waitLeft, const Duration(seconds: 20));
      final after = await g.check('2580', t0.add(const Duration(seconds: 31)));
      expect(after.ok, isTrue);
    });

    test('each further wrong try doubles the wait, up to 30 minutes', () async {
      final g = guard();
      await g.setPin('2580');
      var now = t0;
      final waits = <Duration>[];
      for (var i = 0; i < 20; i++) {
        final r = await g.check('0001', now);
        if (r.outcome == PinOutcome.waiting) {
          waits.add(r.waitLeft);
          now = now.add(r.waitLeft + const Duration(seconds: 1));
        }
      }
      expect(waits.first, const Duration(seconds: 30));
      expect(waits[1], const Duration(minutes: 1));
      expect(waits[2], const Duration(minutes: 2));
      expect(waits.last, const Duration(minutes: 30));
      expect(waits.every((w) => w <= const Duration(minutes: 30)), isTrue);
    });

    test('a right PIN resets the count', () async {
      final g = guard();
      await g.setPin('2580');
      for (var i = 0; i < 3; i++) {
        await g.check('0001', t0);
      }
      expect((await g.check('2580', t0)).ok, isTrue);
      final r = await g.check('0001', t0);
      expect(r.triesLeft, 4);
    });

    test('the wait survives a restart (it is in storage)', () async {
      final m = MemoryPinStorage();
      final g = guard(m);
      await g.setPin('2580');
      for (var i = 0; i < 5; i++) {
        await g.check('0001', t0);
      }
      final again = guard(m); // a new object, as after the app restarts
      expect(await again.waitLeft(t0.add(const Duration(seconds: 5))), const Duration(seconds: 25));
    });

    test('clear removes everything', () async {
      final m = MemoryPinStorage();
      final g = guard(m);
      await g.setPin('2580');
      await g.clear();
      expect(m.data, isEmpty);
      expect(await g.hasPin, isFalse);
    });
  });

  group('store', () {
    AppStore make(DateTime Function() clock, [PinGuard? g]) =>
        AppStore(seedDemo: false, start: t0, clock: clock, pin: g ?? guard());

    test('no PIN: never locks', () async {
      var now = t0;
      final s = make(() => now);
      await s.loadPin();
      s.onLeftApp();
      now = now.add(const Duration(hours: 1));
      s.onBackInApp();
      expect(s.locked, isFalse);
    });

    test('setting a PIN checks it and the repeat', () async {
      final s = make(() => t0);
      expect(await s.setPin('12', '12'), isNotNull);
      expect(await s.setPin('2580', '2581'), isNotNull);
      expect(s.pinOn, isFalse);
      expect(await s.setPin('2580', '2580'), isNull);
      expect(s.pinOn, isTrue);
      expect(s.locked, isFalse); // just set: the person is in the app
    });

    test('opens locked when a PIN exists', () async {
      final g = guard();
      await g.setPin('2580');
      final s = make(() => t0, g);
      await s.loadPin();
      expect(s.locked, isTrue);
      expect(await s.unlock('0001'), isNotNull);
      expect(s.locked, isTrue);
      expect(await s.unlock('2580'), isNull);
      expect(s.locked, isFalse);
    });

    test('a short trip away does not lock, a long one does', () async {
      var now = t0;
      final s = make(() => now);
      await s.setPin('2580', '2580');
      s.onLeftApp();
      now = now.add(const Duration(seconds: 10));
      s.onBackInApp();
      expect(s.locked, isFalse);
      s.onLeftApp();
      now = now.add(const Duration(seconds: 31));
      s.onBackInApp();
      expect(s.locked, isTrue);
    });

    test('change and turn off need the current PIN', () async {
      final s = make(() => t0);
      await s.setPin('2580', '2580');
      expect(await s.changePin('0001', '1357', '1357'), isNotNull);
      expect(await s.changePin('2580', '1357', '1357'), isNull);
      expect(await s.turnOffPin('2580'), isNotNull); // the old one no longer works
      expect(s.pinOn, isTrue);
      expect(await s.turnOffPin('1357'), isNull);
      expect(s.pinOn, isFalse);
      expect(await s.pinGuard.hasPin, isFalse);
    });

    test('the PIN never reaches the event log', () async {
      final s = make(() => t0);
      final n = s.log.length;
      await s.setPin('2580', '2580');
      expect(s.log.length, n);
      expect(s.log.map((e) => e.payload.toString()).any((x) => x.contains('2580')), isFalse);
    });

    test('forgot PIN: erases this phone only, keeps the backup, turns the lock off', () async {
      final s = make(() => t0);
      s.drafts['alias'] = 'An';
      s.register();
      await s.setPin('2580', '2580');
      s.lockNow();
      expect(s.log, isNotEmpty);
      s.eraseThisPhone();
      expect(s.log, isEmpty);
      expect(s.locked, isFalse);
      expect(s.pinOn, isFalse);
      await s.flush();
      expect(await s.pinGuard.hasPin, isFalse);
    });
  });

  group('PIN settings', () {
    testWidgets('hides the wrong-tries explanation', (t) async {
      final s = AppStore(seedDemo: false, start: t0, clock: () => t0, pin: guard());
      await t.pumpWidget(
        StoreScope(
          store: s,
          child: LangScope(
            lang: AppLang.en,
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: WPinSettings()),
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('Wrong tries make the app wait'), findsNothing);
      expect(
        find.textContaining('The app asks for your PIN when you open it'),
        findsOneWidget,
      );

      s.dispose();
    });
  });

  group('lock screen', () {
    Widget host(AppStore s, {VoidCallback? onErased}) => StoreScope(
          store: s,
          child: LangScope(
            lang: AppLang.en,
            child: MaterialApp(home: Scaffold(body: WLockScreen(onErased: onErased ?? () {}))),
          ),
        );

    testWidgets('right PIN unlocks, wrong shows a message', (t) async {
      final s = AppStore(seedDemo: false, start: t0, clock: () => t0, pin: guard());
      await s.setPin('2580', '2580');
      s.lockNow();
      await t.pumpWidget(host(s));
      await t.pump();
      await t.enterText(find.byType(TextField), '0001');
      await t.tap(find.text('Unlock'));
      await t.pumpAndSettle();
      expect(find.textContaining('not right'), findsOneWidget);
      expect(s.locked, isTrue);
      await t.enterText(find.byType(TextField), '2580');
      await t.tap(find.text('Unlock'));
      await t.pumpAndSettle();
      expect(s.locked, isFalse);
    });

    testWidgets('help buttons are there without the PIN', (t) async {
      final s = AppStore(seedDemo: false, start: t0, clock: () => t0, pin: guard());
      await s.setPin('2580', '2580');
      s.lockNow();
      await t.pumpWidget(host(s));
      await t.pump();
      expect(find.textContaining('Call emergency services'), findsOneWidget);
      expect(find.textContaining('Call the hotline'), findsOneWidget);
    });

    testWidgets('forgot PIN asks first, then erases and tells the app', (t) async {
      final s = AppStore(seedDemo: false, start: t0, clock: () => t0, pin: guard());
      await s.setPin('2580', '2580');
      s.lockNow();
      var erased = false;
      await t.pumpWidget(host(s, onErased: () => erased = true));
      await t.pump();
      await t.tap(find.text('I forgot my PIN'));
      await t.pump();
      await t.tap(find.text('Keep my data'));
      await t.pump();
      expect(s.pinOn, isTrue);
      await t.tap(find.text('I forgot my PIN'));
      await t.pump();
      await t.tap(find.text('Erase this phone and start again'));
      await t.pump();
      expect(erased, isTrue);
      expect(s.pinOn, isFalse);
    });
  });
}
