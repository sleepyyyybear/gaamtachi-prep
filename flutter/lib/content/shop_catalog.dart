/// Everything Gaâmtachi can own. Only for fun: coins come from caring, and nothing here touches
/// health. Names are the stable keys (they are what a purchase records and what tr() translates),
/// so rename with care.
enum ShopCategory {
  outfits('Outfits'),
  rooms('Rooms'),
  toys('Toys'),
  voices('Voices');

  const ShopCategory(this.label);
  final String label; // shown on the tab, translated by tr()
  static ShopCategory fromLabel(String? l) =>
      ShopCategory.values.firstWhere((c) => c.label == l, orElse: () => ShopCategory.outfits);
}

/// An outfit goes in one slot; wearing a second item in the same slot replaces the first.
enum WearSlot { head, ear, neck, face, back }

class ShopItem {
  const ShopItem(this.name, this.price, this.category, [this.slot]);
  final String name;
  final int price;
  final ShopCategory category;
  final WearSlot? slot; // outfits only

  bool get wearable => slot != null;
}

const List<ShopItem> kShopCatalog = [
  // outfits (drawn on the pet)
  ShopItem('Scarf', 30, ShopCategory.outfits, WearSlot.neck),
  ShopItem('Bandana', 40, ShopCategory.outfits, WearSlot.neck),
  ShopItem('Hat', 60, ShopCategory.outfits, WearSlot.head),
  ShopItem('Beret', 70, ShopCategory.outfits, WearSlot.head),
  ShopItem('Glasses', 80, ShopCategory.outfits, WearSlot.face),
  ShopItem('Collar', 120, ShopCategory.outfits, WearSlot.neck),
  ShopItem('Flower crown', 150, ShopCategory.outfits, WearSlot.head),
  ShopItem('Cape', 200, ShopCategory.outfits, WearSlot.back),
  ShopItem('Bow', 300, ShopCategory.outfits, WearSlot.ear),
  // rooms
  ShopItem('Plant shelf', 80, ShopCategory.rooms),
  ShopItem('Cozy rug', 100, ShopCategory.rooms),
  ShopItem('Window seat', 140, ShopCategory.rooms),
  ShopItem('Book nook', 180, ShopCategory.rooms),
  ShopItem('Starry ceiling', 220, ShopCategory.rooms),
  ShopItem('Little garden', 260, ShopCategory.rooms),
  // toys
  ShopItem('Ball', 20, ShopCategory.toys),
  ShopItem('Bubbles', 50, ShopCategory.toys),
  ShopItem('Squeaky duck', 40, ShopCategory.toys),
  ShopItem('Plush bear', 70, ShopCategory.toys),
  ShopItem('Kite', 120, ShopCategory.toys),
  ShopItem('Music box', 160, ShopCategory.toys),
  // voices
  ShopItem('Soft voice', 100, ShopCategory.voices),
  ShopItem('Cheerful voice', 100, ShopCategory.voices),
  ShopItem('Sleepy voice', 100, ShopCategory.voices),
  ShopItem('Silly voice', 150, ShopCategory.voices),
];

ShopItem? shopItem(String name) {
  for (final i in kShopCatalog) {
    if (i.name == name) return i;
  }
  return null;
}

Iterable<ShopItem> shopItems(ShopCategory c) => kShopCatalog.where((i) => i.category == c);
