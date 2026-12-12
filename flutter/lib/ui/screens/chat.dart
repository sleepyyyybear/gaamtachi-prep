// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../../store/app_store.dart';
import '../kit.dart';
import 'faq.dart';
import 'model_setup.dart';

const _featureTabIcons = <IconData>[
  Icons.home_outlined,
  Icons.chat_bubble_outline,
  Icons.storefront_outlined,
  Icons.card_giftcard,
];

/// Chat: Gaâmtachi
class AskScreen extends StatelessWidget {
  const AskScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Frequently asked questions',
      nav: 1,
      help: true,
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(['FAQs', 'Chat'], index: 0, routes: [null, R.advisorChat]),
        const FaqContent(),
        WLink('Ask the AI Advisor', to: R.advisorConsent),
        WLink('Find my clinic', to: R.clinicList),
      ],
    );
  }
}

/// Chat: Gaâmtachi, listening (Mic state (not a separate board in the mockup))
class AskListeningScreen extends StatelessWidget {
  const AskListeningScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final hasModel = s.llm?.isLoaded == true && s.rag != null;

    return WScaffold(
      title: 'Chat: Gaâmtachi, listening',
      nav: 1,
      help: true,
      bottom: [
        WInputBar(
          hasModel ? 'Ask Gaâmtachi…' : 'Chat disabled (model not available)',
          mic: hasModel,
          enabled: hasModel,
          channel: 'pet',
        ),
      ],
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(['FAQs', 'Chat'], index: 1, routes: [R.ask, R.advisorChat]),
        if (hasModel) ...[
          WChatLive('pet'),
          WListening(),
          WS(
            'When you stop, your words appear in the box. Nothing is sent until you press Send.',
          ),
        ] else
          WNote(
            'Gaâmtachi chat setup is required before starting a conversation.',
            tone: 'warn',
          ),
      ],
    );
  }
}

/// Chat: Gaâmtachi (offline)
class AskOfflineScreen extends StatelessWidget {
  const AskOfflineScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final hasModel = s.llm?.isLoaded == true && s.rag != null;

    return WScaffold(
      title: 'Chat: Gaâmtachi (offline)',
      nav: 1,
      help: true,
      bottom: [
        WInputBar(
          hasModel ? 'Ask Gaâmtachi…' : 'Chat disabled (model not available)',
          mic: hasModel,
          enabled: hasModel,
          channel: 'pet',
        ),
      ],
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(['FAQs', 'Chat'], index: 1, routes: [R.ask, R.advisorChat]),
        WNote(
          hasModel
              ? 'You\'re offline. Gaâmtachi still works.'
              : 'You\'re offline. Model not available.',
          tone: hasModel ? 'info' : 'warn',
        ),
        if (hasModel) WChatLive('pet'),
        WProto(
          'Prototype: back online',
          to: R.ask,
          act: (c) {
            StoreScope.of(c).toggleOnline(true);
            return null;
          },
        ),
      ],
    );
  }
}

/// Before you ask the AI Advisor
class AdvisorConsentScreen extends StatelessWidget {
  const AdvisorConsentScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Before you ask the AI Advisor',
      nav: 1,
      children: [
        WPet(label: 'Gaâmtachi with a helper', size: 90, mood: WPetMood.calm),
        WH('Before you ask the AI Advisor'),
        WCard(
          children: [
            WS('What it sees'),
            WP(
              'Your question after the app removes phone numbers, emails, links and names it already knows, plus a short summary of your regimen and streak. It is sent to our Advisor gateway when you ask online, including potentially sensitive or crisis content. Redaction can miss an unfamiliar name or place, so please do not type your name or where you live.',
            ),
            WP(
              'If cloud Decision 1 routing is enabled for this build, Google also classifies the redacted question. This classification may incur Google usage or cost even when no answer is generated and no monthly Advisor question is used.',
            ),
          ],
        ),
        WCard(
          children: [
            WS('What it never sees'),
            WP(
              'Your dose log, your journal, or your sign-in account name and phone number.',
            ),
          ],
        ),
        WCard(
          children: [
            WS('Signing in'),
            WP(
              'The Advisor needs you to sign in with Google or Apple, only to keep a fair monthly limit. It knows you by a code made from your sign-in. It never sees your name or email. Google or Apple will know you use this app.',
            ),
          ],
        ),
        WNote(
          'It is an AI, not a doctor. Answers are labelled and cite guidelines.',
          tone: 'info',
        ),
        WCheck('I understand and I agree', on: false),
        WAdvisorAgree(),
        WBtn('No thanks', to: R.ask),
      ],
    );
  }
}

/// Chat: AI Advisor
class AdvisorChatScreen extends StatefulWidget {
  const AdvisorChatScreen({
    super.key,
    this.installBundle,
    this.prepareModels,
    this.verifyModels,
  });

  final Future<void> Function(AppStore store)? installBundle;
  final Future<bool> Function(AppStore store)? prepareModels;
  final Future<bool> Function(AppStore store)? verifyModels;

  @override
  State<AdvisorChatScreen> createState() => _AdvisorChatScreenState();
}

class _AdvisorChatScreenState extends State<AdvisorChatScreen> {
  AppStore? _store;
  bool _initialized = false;
  bool _petMode = false;
  bool _petReady = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = StoreScope.of(context);
    if (!identical(_store, store)) {
      _store?.removeListener(_onStoreChanged);
      _store = store;
      store.addListener(_onStoreChanged);
    }
    if (!_initialized) {
      _initialized = true;
      _petReady =
          store.supportsPetChat &&
          store.llm?.isLoaded == true &&
          store.rag != null;
    }
  }

  @override
  void dispose() {
    _store?.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    final store = _store;
    if (!mounted || !_petMode || store == null || store.petSessionActive) {
      return;
    }
    setState(() {
      _petMode = false;
      _petReady = false;
    });
  }

  Future<void> _selectMode(int index) async {
    final store = StoreScope.of(context);
    if (index == 1) {
      if (_petMode || !store.supportsPetChat) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(dialogContext.tr('Set up Gaâmtachi chat?')),
          content: Text(
            dialogContext.tr(
              'Gaâmtachi runs on this device. First-time setup verifies its knowledge base and downloads about 610 MB of language models. Wi-Fi is recommended. Continue?',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(dialogContext.tr('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(dialogContext.tr('Yes')),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      store.beginPetSession();
      setState(() {
        _petMode = true;
        _petReady = store.llm?.isLoaded == true && store.rag != null;
      });
      return;
    }
    if (!_petMode) return;
    setState(() {
      _petMode = false;
      _petReady = false;
    });
    unawaited(store.unloadPetResources());
  }

  void _openModelPicker() {
    final petAvailable = _store?.supportsPetChat == true;
    if (!petAvailable) return;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 12, bottom: 8),
                child: Text(
                  sheetContext.tr('Choose a chat model'),
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
              ),
              _modelOption(
                sheetContext,
                emoji: '🤖',
                title: 'AI Advisor',
                subtitle: 'Online AI guidance',
                selected: !_petMode,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_selectMode(0));
                },
              ),
              if (petAvailable)
                _modelOption(
                  sheetContext,
                  emoji: '🐶',
                  title: 'Gaâmtachi',
                  subtitle: 'On-device • private & offline',
                  selected: _petMode,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    unawaited(_selectMode(1));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modelOption(
    BuildContext context, {
    required String emoji,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) => ListTile(
    selected: selected,
    selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    leading: Text(emoji, style: const TextStyle(fontSize: 28)),
    title: Text(context.tr(title)),
    subtitle: Text(context.tr(subtitle)),
    trailing: selected ? const Icon(Icons.check) : null,
    onTap: onTap,
  );

  void _onPetReady() {
    if (!mounted || !_petMode || _store?.petSessionActive != true) return;
    setState(() => _petReady = true);
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final petAvailable = s.supportsPetChat;
    final petReady = _petReady || (s.llm?.isLoaded == true && s.rag != null);
    return WScaffold(
      title: _petMode ? 'Chat: Gaâmtachi' : 'Chat: AI Advisor',
      nav: 1,
      help: true,
      bottom: [
        WInputBar(
          _petMode ? 'Ask Gaâmtachi…' : 'Ask the Advisor…',
          mic: false,
          enabled: !_petMode || petReady,
          channel: _petMode ? 'pet' : 'ai',
          modeEmoji: petAvailable ? (_petMode ? '🐶' : '🤖') : null,
          onModePressed: petAvailable ? _openModelPicker : null,
        ),
      ],
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(['FAQs', 'Chat'], index: 1, routes: [R.ask, null]),
        if (_petMode && petAvailable) ...[
          if (petReady) ...[
            WChatLive('pet'),
          ] else
            ModelSetupPanel(
              installBundle: widget.installBundle,
              prepareModels: widget.prepareModels,
              verifyModels: widget.verifyModels,
              onReady: _onPetReady,
              onCancel: () => unawaited(_selectMode(0)),
            ),
        ] else ...[
          WNote(
            'AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.',
            tone: 'info',
          ),
          WChatLive('ai'),
          WAdvisorFeedback(),
          WS(
            tr('Questions left this month: {advisorQuestionsLeft}', {
              'advisorQuestionsLeft': s.advisorQuestionsLeft,
            }),
          ),
          WLink('What the Advisor remembers', to: R.advisorMemory),
          WProto(
            'Prototype: switch internet off',
            to: R.advisorOffline,
            act: (c) {
              StoreScope.of(c).toggleOnline(false);
              return null;
            },
          ),
        ],
      ],
    );
  }
}

/// Chat: AI Advisor (offline)
class AdvisorOfflineScreen extends StatelessWidget {
  const AdvisorOfflineScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final hasEdgeLlm = s.llm != null && s.llm!.isLoaded;
    return WScaffold(
      title: 'Chat: AI Advisor (offline)',
      nav: 1,
      help: true,
      bottom: [
        WInputBar(
          hasEdgeLlm ? 'Ask the on-device Advisor…' : 'Needs internet',
          mic: true,
          enabled: hasEdgeLlm,
          channel: 'ai',
        ),
      ],
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(['FAQs', 'Chat'], index: 1, routes: [R.ask, R.advisorChat]),
        WNote(
          hasEdgeLlm ? 'On-device AI Active · Offline' : 'Needs internet',
          tone: hasEdgeLlm ? 'info' : 'warn',
        ),
        WNote(
          'AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.',
          tone: 'info',
        ),
        WChatLive('ai'),
        if (!hasEdgeLlm) ...[
          if (s.isDownloadingModel)
            WCard(
              children: [
                WS('Downloading Offline AI Companion…'),
                WP(
                  s.modelDownloadStatus ??
                      '${(s.modelDownloadProgress * 100).toStringAsFixed(0)}%',
                ),
              ],
            )
          else ...[
            WCard(
              children: [
                WP('While you\'re offline:'),
                WBtn('Ask Gaâmtachi', to: R.ask),
                if (s.modelDownloadError != null)
                  WNote(s.modelDownloadError!, tone: 'warn'),
                WBtn('Find my clinic', to: R.clinicList),
              ],
            ),
          ],
        ],
        WProto(
          'Prototype: back online',
          to: R.advisorChat,
          act: (c) {
            StoreScope.of(c).toggleOnline(true);
            return null;
          },
        ),
      ],
    );
  }
}
