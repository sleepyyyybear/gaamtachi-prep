// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../../models/device_profile.dart';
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
class AskScreen extends StatefulWidget {
  const AskScreen({
    super.key,
    this.installBundle,
    this.prepareModels,
    this.verifyModels,
  });

  final Future<void> Function(AppStore store)? installBundle;
  final Future<bool> Function(AppStore store)? prepareModels;
  final Future<bool> Function(AppStore store)? verifyModels;

  @override
  State<AskScreen> createState() => _AskScreenState();
}

class _AskScreenState extends State<AskScreen> {
  bool _initialized = false;
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final store = StoreScope.of(context);
    _ready =
        kLocalAiAlphaEnabled &&
        store.supportsDeviceModelSetup &&
        store.llm?.isLoaded == true &&
        store.rag != null;
  }

  void _onReady() {
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final faqOnly =
        !kLocalAiAlphaEnabled ||
        store.inferenceBackend == LlmBackendType.disabled;
    return WScaffold(
      title: faqOnly ? 'Frequently asked questions' : 'Chat: Gaâmtachi',
      nav: 1,
      help: true,
      bottom: _ready ? [WInputBar('Ask Gaâmtachi…', channel: 'pet')] : const [],
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(
          [faqOnly ? 'FAQs' : 'Gaâmtachi', 'AI Advisor'],
          index: 0,
          routes: [R.ask, R.advisorChat],
        ),
        if (faqOnly)
          const FaqContent()
        else if (_ready)
          WChatLive('pet')
        else
          ModelSetupPanel(
            installBundle: widget.installBundle,
            prepareModels: widget.prepareModels,
            verifyModels: widget.verifyModels,
            onReady: _onReady,
          ),
        WLink('Ask the AI Advisor', to: R.advisorConsent),
        WLink('Find my clinic', to: R.clinicList),
        if (_ready) ...[
          WProto(
            'Prototype: switch internet off',
            to: R.askOffline,
            act: (c) {
              StoreScope.of(c).toggleOnline(false);
              return null;
            },
          ),
          WProto('Prototype: mic is listening', to: R.askListening),
        ],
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
    final hasModel =
        kLocalAiAlphaEnabled && s.llm?.isLoaded == true && s.rag != null;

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
        WTabs(
          ['Gaâmtachi', 'AI Advisor'],
          index: 0,
          routes: [R.ask, R.advisorChat],
        ),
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
    final hasModel =
        kLocalAiAlphaEnabled && s.llm?.isLoaded == true && s.rag != null;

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
        WTabs(
          ['Gaâmtachi', 'AI Advisor'],
          index: 0,
          routes: [R.ask, R.advisorChat],
        ),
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
              'Your question, with phone numbers, emails and links removed, and a short summary: your regimen and streak. Please do not type your name or where you live.',
            ),
          ],
        ),
        WCard(
          children: [
            WS('What it never sees'),
            WP('Your dose log, your journal, your name and your phone number.'),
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
class AdvisorChatScreen extends StatelessWidget {
  const AdvisorChatScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Chat: AI Advisor',
      nav: 1,
      help: true,
      bottom: [
        WInputBar('Ask the Advisor…', mic: true, enabled: true, channel: 'ai'),
      ],
      children: [
        WTabs(
          ['Room', 'Chat', 'Shop', 'Rewards'],
          index: 1,
          routes: [R.petRoom, R.ask, R.shop, R.rewards],
          icons: _featureTabIcons,
        ),
        WTabs(
          ['Gaâmtachi', 'AI Advisor'],
          index: 1,
          routes: [R.ask, R.advisorChat],
        ),
        WNote('AI Advisor · not a doctor', tone: 'info'),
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
        WTabs(
          ['Gaâmtachi', 'AI Advisor'],
          index: 1,
          routes: [R.ask, R.advisorChat],
        ),
        WNote(
          hasEdgeLlm ? 'On-device AI Active · Offline' : 'Needs internet',
          tone: hasEdgeLlm ? 'info' : 'warn',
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
