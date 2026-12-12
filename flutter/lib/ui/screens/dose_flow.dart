// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

/// Dose logged
class TakenScreen extends StatelessWidget {
  const TakenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Dose logged',
      nav: 0,
      children: [
        WPet(label: 'Gaâmtachi very happy', size: 140, mood: WPetMood.happy),
        WH('Right on time!'),
        WCard(tone: 'warn', children: [WS('Coins found'), WRow(tr('{rewardLabel}', {'rewardLabel': s.rewardLabel}), trail: tr('+{rewardCoins}', {'rewardCoins': s.rewardCoins})), WRow('Mood check-in if you do it', trail: '+2'), WRow('New total', trail: tr('{coins}', {'coins': s.coins}))]),
        WStats([WStat(tr('{streak} days', {'streak': s.streak}), 'Streak', 'Growing'), WStat(tr('{together} days', {'together': s.together}), 'Together', 'Never resets')]),
        WBtn('Mood check-in', to: R.checkin, primary: true),
        WBtn('Back to Gaâmtachi\'s room', to: R.petRoom),
        WLink('Home', to: R.home),
        WProto('Prototype: a milestone day', to: R.milestone, act: (c) => StoreScope.of(c).demoMilestone()),
      ],
    );
  }
}

/// Dose logged, a bit late
class TakenLateScreen extends StatelessWidget {
  const TakenLateScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Dose logged, a bit late',
      nav: 0,
      children: [
        WPet(label: 'Gaâmtachi glad you\'re here', size: 140, mood: WPetMood.happy),
        WH('Thank you for telling me'),
        WCard(tone: 'warn', children: [WRow('Fewer coins for a late log', trail: tr('+{rewardCoins}', {'rewardCoins': s.rewardCoins})), WS('Days together never reset. Gaâmtachi never leaves.')]),
        WBtn('Home', to: R.home, primary: true),
        WLink('Gaâmtachi\'s room', to: R.petRoom),
      ],
    );
  }
}

/// Honest skip
class SkipScreen extends StatelessWidget {
  const SkipScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Honest skip',
      nav: 0,
      children: [
        WPet(label: 'Gaâmtachi listening', size: 140, mood: WPetMood.calm),
        WH('Thanks for being honest'),
        WP('Why was it skipped?'),
        WChips(['Forgot', 'Side effects', 'Ran out', 'Felt unwell', 'Other'], selected: 0),
        WNote('Telling Gaâmtachi never costs more than staying quiet. You earn a few coins.', tone: 'good'),
        WCoin('A few coins for being honest', to: null),
        WBtn('Done', to: R.home, primary: true, act: (c) { StoreScope.of(c).skipDose(); return null; }),
        WLink('I need advice', to: R.help),
      ],
    );
  }
}

class _MoodOption {
  const _MoodOption({
    required this.key,
    required this.label,
    required this.emoji,
    required this.petMood,
    required this.reply,
  });

  final String key;
  final String label;
  final String emoji;
  final WPetMood petMood;
  final String reply;
}

const _moodOptions = <_MoodOption>[
  _MoodOption(
    key: 'rough',
    label: 'Rough',
    emoji: '😣',
    petMood: WPetMood.waiting,
    reply: 'Rough days are a lot to carry. I\'m right here with you.',
  ),
  _MoodOption(
    key: 'low',
    label: 'Low',
    emoji: '😔',
    petMood: WPetMood.calm,
    reply: 'That sounds like a heavy day, and I\'m glad you stopped by.',
  ),
  _MoodOption(
    key: 'okay',
    label: 'Okay',
    emoji: '😐',
    petMood: WPetMood.calm,
    reply: 'Steady is good. Thanks for checking in with me.',
  ),
  _MoodOption(
    key: 'good',
    label: 'Good',
    emoji: '🙂',
    petMood: WPetMood.happy,
    reply: 'Glad to hear today is feeling good!',
  ),
  _MoodOption(
    key: 'great',
    label: 'Great',
    emoji: '😄',
    petMood: WPetMood.happy,
    reply: 'Love that for you — let\'s celebrate the good energy!',
  ),
];

/// Mood check-in
class CheckinScreen extends StatefulWidget {
  const CheckinScreen({super.key});

  @override
  State<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends State<CheckinScreen> {
  int _selectedIndex = 2;

  @override
  Widget build(BuildContext context) {
    final selected = _moodOptions[_selectedIndex];
    return WScaffold(
      title: 'Mood check-in',
      back: false,
      nav: 2,
      children: [
        WBubble('How are you today?'),
        WPet(label: 'Gaâmtachi listening', size: 120, mood: selected.petMood),
        Row(
          children: [
            for (var i = 0; i < _moodOptions.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: _MoodButton(
                    option: _moodOptions[i],
                    selected: i == _selectedIndex,
                    onTap: () => setState(() => _selectedIndex = i),
                  ),
                ),
              ),
          ],
        ),
        WBubble(selected.reply),
        WField('Want to tell me more? (optional)', hint: 'Type here', obscure: false, lines: 3),
        WS('Only your mood is saved. Words you type are thrown away once I\'ve understood them.'),
        WBtn('Done, +2 coins', to: R.home, primary: true, act: (c) {
          StoreScope.of(c).moodCheckIn(selected.key);
          return null;
        }),
      ],
    );
  }
}

class _MoodButton extends StatelessWidget {
  const _MoodButton({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final _MoodOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(option.emoji, style: const TextStyle(fontSize: 24)),
        const SizedBox(height: 4),
        Text(
          context.tr(option.label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ],
    );
    const padding = EdgeInsets.symmetric(horizontal: 4, vertical: 10);
    const minSize = Size(0, 68);
    return selected
        ? FilledButton(
            style: FilledButton.styleFrom(padding: padding, minimumSize: minSize),
            onPressed: onTap,
            child: content,
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(padding: padding, minimumSize: minSize),
            onPressed: onTap,
            child: content,
          );
  }
}
