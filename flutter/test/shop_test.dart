import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/content/shop_catalog.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/bong.dart';

Widget host(AppStore s, Widget child) {
  L10n.lang = AppLang.en;
  return StoreScope(
    store: s,
    child: LangScope(
      lang: AppLang.en,
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

Widget fullScreenHost(AppStore s, Widget child) {
  L10n.lang = AppLang.en;
  return StoreScope(
    store: s,
    child: LangScope(
      lang: AppLang.en,
      child: MaterialApp(home: child),
    ),
  );
}

/// Buys [name], playing on-time dose days to earn the coins first (demo clock).
void own(AppStore s, String name) {
  if (s.p.owned.contains(name)) return;
  s.selectItem(name, 0);
  var guard = 0;
  while (!s.buySelected() && guard++ < 300) {
    s.advanceToNext(s.p.doseHour, s.p.doseMinute + 5);
    s.logDose();
    s.selectItem(name, 0);
  }
  expect(s.p.owned, contains(name));
}

void main() {
  group('the catalog', () {
    test('names are unique, prices are positive, outfits have a slot', () {
      final names = kShopCatalog.map((i) => i.name).toList();
      expect(names.toSet().length, names.length);
      for (final i in kShopCatalog) {
        expect(i.price, greaterThan(0), reason: i.name);
        expect(i.wearable, i.category == ShopCategory.outfits, reason: i.name);
        expect(i.name.contains(','), isFalse, reason: i.name); // stored in a comma list
      }
      for (final c in ShopCategory.values) {
        expect(shopItems(c), isNotEmpty);
      }
    });

    test('selecting uses the catalog price, not the one the screen passes', () {
      final s = AppStore();
      s.selectItem('Cape', 1);
      expect(s.itemPrice, 200);
    });
  });

  group('wearing', () {
    test('cannot wear what is not owned', () {
      final s = AppStore();
      s.wear('Cape', true);
      expect(s.wearing, isEmpty);
    });

    test('a new outfit goes on at once; one item per slot', () {
      final s = AppStore();
      own(s, 'Scarf');
      own(s, 'Collar'); // same slot (neck)
      expect(s.wearing, {'Collar'});
      own(s, 'Hat');
      expect(s.wearing, {'Collar', 'Hat'});
    });

    test('take off and put back on', () {
      final s = AppStore();
      own(s, 'Scarf');
      s.selectItem('Scarf', 30);
      s.toggleWearSelected();
      expect(s.wearing, isEmpty);
      s.toggleWearSelected();
      expect(s.wearing, {'Scarf'});
    });

    test('rooms, toys and voices are owned but never worn', () {
      final s = AppStore();
      own(s, 'Ball');
      expect(s.p.owned, contains('Ball'));
      s.wear('Ball', true);
      expect(s.wearing, isEmpty);
    });

    test('a hand-edited setting cannot dress the pet in something not owned', () {
      final s = AppStore();
      s.setSetting('wearing', 'Cape,Bow,Nonsense');
      expect(s.wearing, isEmpty);
    });
  });

  group('the shop screen', () {
    testWidgets('uses the Shop title and omits the fun disclaimer', (t) async {
      final s = AppStore(seedDemo: false);
      await t.pumpWidget(fullScreenHost(s, const ShopScreen()));

      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Shop'),
        ),
        findsOneWidget,
      );
      expect(
        find.text('Only for fun. No limited-time offers. Can\'t pay with money.'),
        findsNothing,
      );
      s.dispose();
    });

    testWidgets('tabs switch the items shown', (t) async {
      final s = AppStore();
      await t.pumpWidget(host(s, const Column(children: [WChips(['Outfits', 'Rooms', 'Toys', 'Voices'], draft: 'shopTab'), WShopGrid()])));
      expect(find.text('Scarf'), findsOneWidget);
      expect(find.text('Ball'), findsNothing);
      await t.tap(find.text('Toys'));
      await t.pump();
      expect(find.text('Ball'), findsOneWidget);
      expect(find.text('Scarf'), findsNothing);
    });

    testWidgets('an owned outfit offers Put on / Take off instead of Buy', (t) async {
      final s = AppStore();
      own(s, 'Scarf');
      s.selectItem('Scarf', 30);
      await t.pumpWidget(host(s, const WShopCard()));
      expect(find.text('Buy'), findsNothing);
      expect(find.text('Take off'), findsOneWidget);
      await t.tap(find.text('Take off'));
      await t.pump();
      expect(s.wearing, isEmpty);
    });

    testWidgets('every outfit draws without error on both animals', (t) async {
      final s = AppStore();
      for (final i in shopItems(ShopCategory.outfits)) {
        await t.pumpWidget(host(s, WPet(outfit: {i.name})));
        expect(t.takeException(), isNull, reason: i.name);
      }
    });
  });
}
