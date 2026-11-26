// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

WTabs _featureTabs(int index) => WTabs(
  ['Room', 'Chat', 'Shop', 'Rewards'],
  index: index,
  icons: const [
    Icons.home_outlined,
    Icons.chat_bubble_outline,
    Icons.storefront_outlined,
    Icons.card_giftcard,
  ],
  routes: [R.petRoom, R.ask, R.shop, R.rewards],
);

/// Gaâmtachi's room
class PetRoomScreen extends StatelessWidget {
  const PetRoomScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Gaâmtachi\'s room',
      nav: 1,
      children: [
        _featureTabs(0),
        WCoin(tr('{coins} coins', {'coins': s.coins}), to: R.rewards),
        WPet(label: 'Gaâmtachi in the room', size: 180, mood: WPetMood.calm),
        WRow('Feed', sub: 'Free, as much as you like'),
        WRow('Play', sub: 'Free'),
        WRow('Cuddle', sub: 'Free'),
        WCard(
          children: [
            WH('Today with Gaâmtachi'),
            WRow('Mood check-in', sub: '+2 coins, once a day', to: R.checkin),
            WRow('Learning card', sub: '+2 coins, once a day', to: R.learnCard),
            WRow(
              'Catch the stars',
              sub: 'Just for fun, no coins',
              to: R.miniGame,
            ),
          ],
        ),
        WBtn('Dress up', to: R.shop),
      ],
    );
  }
}

/// Gaâmtachi shop
class ShopScreen extends StatelessWidget {
  const ShopScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Gaâmtachi shop',
      nav: 1,
      children: [
        _featureTabs(2),
        WPet(label: 'Gaâmtachi, dressed up', size: 120, mood: WPetMood.calm),
        WCoin(tr('{coins} coins', {'coins': s.coins}), to: R.rewards),
        WChips(
          ['Outfits', 'Rooms', 'Toys', 'Voices'],
          selected: 0,
          draft: 'shopTab',
        ),
        WShopGrid(),
        WShopCard(),
        WNote('Not enough coins? No rush. See how coins work.', tone: 'info'),
        WLink('How coins work', to: R.earnCoins),
        WS('Only for fun. No limited-time offers. Can\'t pay with money.'),
      ],
    );
  }
}

/// Rewards
class RewardsScreen extends StatelessWidget {
  const RewardsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Rewards',
      nav: 1,
      children: [
        _featureTabs(3),
        WCard(
          tone: 'warn',
          children: [
            WS('Coin balance'),
            WH(tr('{coins} coins', {'coins': s.coins})),
          ],
        ),
        WCard(children: [WS('Recent'), WRecentCoins()]),
        WBar(
          'Progress to the 50-day gift',
          s.together / 50,
          trail: tr('{together} of 50', {'together': s.together}),
        ),
        WRow(
          'Streak freezes',
          sub: tr('{freezes} left this month', {'freezes': s.freezes}),
        ),
        WRow('How coins work', to: R.earnCoins),
        WRow('Milestones', to: R.journey),
      ],
    );
  }
}

/// How coins work
class EarnCoinsScreen extends StatelessWidget {
  const EarnCoinsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'How coins work',
      children: [
        WH('How coins work'),
        WRow('Main source', sub: 'Taking your dose'),
        WRow('Small', sub: 'Honest skip, check-in, learning card (once a day)'),
        WRow('Bonus', sub: 'Health tasks: HIV test, refill, clinic visit'),
        WRow('Capped monthly', sub: '2-1-1 missions'),
        WNote(
          'Coins never go down. Nothing health-related can be bought.',
          tone: 'good',
        ),
        WS('[Amounts to be tuned]'),
      ],
    );
  }
}

/// Our journey
class JourneyScreen extends StatelessWidget {
  const JourneyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Our journey',
      nav: 1,
      children: [
        WPet(label: 'Gaâmtachi growing', size: 120, mood: WPetMood.happy),
        WH(tr('{together} days together', {'together': s.together})),
        WS('This never resets.'),
        WJourney(),
        WS('Freeze days are placeholders, to be tuned.'),
      ],
    );
  }
}

/// Milestone gift
class MilestoneScreen extends StatelessWidget {
  const MilestoneScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Milestone gift',
      nav: 1,
      children: [
        WPet(label: 'Gaâmtachi with a gift', size: 140, mood: WPetMood.happy),
        WH('A gift for you'),
        WP(
          tr('We\'ve been together {giftDays} days.', {'giftDays': s.giftDays}),
        ),
        WCard(
          tone: 'warn',
          children: [
            WH('Golden collar'),
            WP('A free cosmetic gift + 1 streak freeze'),
          ],
        ),
        WBtn(
          'Open the gift',
          to: null,
          primary: true,
          act: (c) {
            StoreScope.of(c).openGift();
            return kStay;
          },
        ),
        WBtn('Back to Gaâmtachi\'s room', to: R.petRoom),
      ],
    );
  }
}

/// Learning card
class LearnCardScreen extends StatelessWidget {
  const LearnCardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Learning card',
      nav: 1,
      children: [WLearningCard()],
    );
  }
}

/// Catch the stars
class MiniGameScreen extends StatelessWidget {
  const MiniGameScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Catch the stars',
      nav: 1,
      children: [
        WH('Catch the stars'),
        WS('Just for fun. No timer, no coins, nothing is saved.'),
        WS('Drag Gaâmtachi left and right to catch the falling stars.'),
        WStarGame(),
        WBtn('Back to Gaâmtachi\'s room', to: R.petRoom),
      ],
    );
  }
}
