import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../content/shop_catalog.dart';
import '../l10n/l10n.dart';
import '../store/store_scope.dart';
import 'kit.dart' show WBtn, WCard, WH, WP, kStay;
import 'pet.dart';

/// The shop tabs (Outfits, Rooms, Toys, Voices). The tab is kept in the form drafts.
const String kShopTabDraft = 'shopTab';

/// The grid for the chosen tab. Outfits show the pet wearing that one item; the rest show an
/// icon. A tick means owned; a green outline means selected.
class WShopGrid extends StatelessWidget {
  const WShopGrid({super.key});

  static IconData _icon(ShopCategory c) {
    switch (c) {
      case ShopCategory.outfits:
        return Icons.checkroom;
      case ShopCategory.rooms:
        return Icons.chair_outlined;
      case ShopCategory.toys:
        return Icons.toys_outlined;
      case ShopCategory.voices:
        return Icons.record_voice_over_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final tab = ShopCategory.fromLabel(s.drafts[kShopTabDraft]);
    final items = shopItems(tab).toList();
    return GridView.count(
      crossAxisCount: 3,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 0.82,
      children: [
        for (final i in items)
          Semantics(
            button: true,
            selected: s.selectedItem == i.name,
            label: '${context.tr(i.name)}, ${context.tr('{n} coins', {'n': i.price})}',
            child: InkWell(
              borderRadius: BorderRadius.circular(WRadius.row),
              onTap: () => s.selectItem(i.name, i.price),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(WRadius.row),
                  border: Border.all(
                      color: s.selectedItem == i.name
                          ? WColors.accentFor(context)
                          : Colors.transparent,
                      width: 2,
                    ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      height: 56,
                      child: i.wearable
                          ? WPet(outfit: <String>{i.name}, size: 56, label: i.name)
                          : Icon(_icon(i.category), size: 34),
                    ),
                    const SizedBox(height: 4),
                    Text(context.tr(i.name),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    s.p.owned.contains(i.name)
                        ? Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(
                              Icons.check_circle,
                              size: 14,
                              color: WColors.accentFor(context),
                            ),
                            const SizedBox(width: 4),
                            Text(context.tr(s.wearing.contains(i.name) ? 'Wearing' : 'Yours'),
                                style: const TextStyle(fontSize: 12)),
                          ])
                        : Text(context.tr('{n} coins', {'n': i.price}), style: const TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Under the grid: buy the selected item, or (for an outfit already owned) put it on or take
/// it off. Nothing here can cost money or reach the health data.
class WShopCard extends StatelessWidget {
  const WShopCard({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final owned = s.selectedOwned;
    if (!owned) {
      return WCard(children: [
        WH(context.tr('Buy "{item}"?', {'item': context.tr(s.selectedItem)})),
        WP(context.tr('{price} coins · {left} left', {'price': s.itemPrice, 'left': s.itemLeft})),
        WBtn('Buy', primary: true, act: (c) {
          final ok = s.buySelected();
          ScaffoldMessenger.of(c).showSnackBar(SnackBar(
              content: Text(context.tr(ok ? 'Added to the room' : 'No rush. You will get there.'))));
          return kStay;
        }),
      ]);
    }
    return WCard(children: [
      WH(context.tr(s.selectedItem)),
      if (s.selectedWearable) ...[
        WP(context.tr(s.selectedWorn ? 'Wearing it now.' : 'You own this.')),
        WBtn(s.selectedWorn ? 'Take off' : 'Put on', primary: true, act: (c) {
          s.toggleWearSelected();
          return kStay;
        }),
      ] else
        WP(context.tr('In the room.')),
    ]);
  }
}
