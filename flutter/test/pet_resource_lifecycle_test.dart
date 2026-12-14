import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/models/model_loader_platform.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';
import 'package:gaamtachi/services/semantic_safety_net.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/chat.dart';
import 'package:gaamtachi/ui/screens/faq.dart';

void main() {
  setUp(() => L10n.lang = AppLang.en);

  test(
    'unloading is idempotent and disposes both Pet resources once',
    () async {
      final engine = _FakeEngine();
      final knowledge = _FakeKnowledge();
      final store = AppStore(seedDemo: false)
        ..llm = engine
        ..rag = knowledge;
      store.beginPetSession();

      await Future.wait([
        store.unloadPetResources(),
        store.unloadPetResources(),
      ]);

      expect(store.llm, isNull);
      expect(store.rag, isNull);
      expect(engine.stopCalls, 0);
      expect(engine.disposeCalls, 1);
      expect(knowledge.closeCalls, 1);
      expect(store.petSessionActive, isFalse);
      store.dispose();
    },
  );

  test('unloading stops generation and ignores its late answer', () async {
    final engine = _FakeEngine();
    final knowledge = _FakeKnowledge();
    final store = AppStore(seedDemo: false)
      ..llm = engine
      ..rag = knowledge;
    store.beginPetSession();

    store.sendPet('Can I ask about PrEP?');
    await engine.completeStarted.future;
    final generation = store.petPendingAnswer!;

    await store.unloadPetResources();
    engine.output.complete('Late answer should not be shown');
    await generation;

    expect(engine.stopCalls, 1);
    expect(engine.disposeCalls, 1);
    expect(knowledge.closeCalls, 1);
    expect(
      store.petChat.any((message) => message.text.contains('Late answer')),
      isFalse,
    );
    expect(
      store.petChat.where((message) => message.text == 'Thinking…'),
      isEmpty,
    );
    store.dispose();
  });

  test('pet chat does not display retrieved references', () async {
    final engine = _FakeEngine();
    final knowledge = _FakeKnowledge();
    final store = AppStore(seedDemo: false)
      ..llm = engine
      ..rag = knowledge;
    store.beginPetSession();

    store.sendPet('Can I ask about PrEP?');
    await engine.completeStarted.future;
    final generation = store.petPendingAnswer!;
    engine.output.complete('Take PrEP as prescribed.');
    await generation;

    expect(store.petChat.last.text, 'Take PrEP as prescribed.');
    expect(store.petChat.last.text, isNot(contains('PrEP guidance')));
    store.dispose();
  });

  test(
    'a model that finishes loading after unload is disposed, not attached',
    () async {
      final loading = Completer<LoadedModels>();
      final engine = _FakeEngine();
      final knowledge = _FakeKnowledge();
      final store = AppStore(
        seedDemo: false,
        petModelLoader: () => loading.future,
      );
      store.beginPetSession();

      final load = store.loadProvisionedModels();
      await store.unloadPetResources();
      loading.complete(
        LoadedModels(
          semantic: const NoSemanticSafetyNet(),
          report: ModelReport(),
          llm: engine,
          rag: knowledge,
        ),
      );
      await load;

      expect(store.llm, isNull);
      expect(store.rag, isNull);
      expect(engine.disposeCalls, 1);
      expect(knowledge.closeCalls, 1);
      store.dispose();
    },
  );

  testWidgets(
    'FAQ route preserves resources; direct non-FAQ navigation unloads',
    (tester) async {
      final engine = _FakeEngine();
      final knowledge = _FakeKnowledge();
      final store = AppStore(seedDemo: false);

      await tester.pumpWidget(
        GaamtachiApp(store: store, initialRoute: R.ask, webFrame: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(WTabs).last,
          matching: find.text('Chat'),
        ),
      );
      await tester.pumpAndSettle();
      store
        ..llm = engine
        ..rag = knowledge
        ..beginPetSession();
      await tester.tap(
        find.descendant(
          of: find.byType(WTabs).at(1),
          matching: find.text('FAQs'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FaqContent), findsOneWidget);
      expect(store.petSessionActive, isTrue);
      expect(store.llm, same(engine));
      expect(engine.disposeCalls, 0);
      expect(knowledge.closeCalls, 0);

      final faqContext = tester.element(find.byType(AskScreen));
      Navigator.of(faqContext).pushReplacementNamed(R.shop);
      await tester.pumpAndSettle();

      expect(store.petSessionActive, isFalse);
      expect(store.llm, isNull);
      expect(store.rag, isNull);
      expect(engine.disposeCalls, 1);
      expect(knowledge.closeCalls, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    },
  );

  testWidgets('switching from Pet to Advisor unloads local resources', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final knowledge = _FakeKnowledge();
    final store = AppStore(
      seedDemo: false,
      deviceProfile: const DeviceProfile(
        platform: DevicePlatformKind.linux,
        totalMemoryMb: 8192,
      ),
    );

    await tester.pumpWidget(
      GaamtachiApp(store: store, initialRoute: R.advisorChat, webFrame: false),
    );
    await tester.pumpAndSettle();
    store
      ..llm = engine
      ..rag = knowledge
      ..beginPetSession();
    await tester.tap(find.byTooltip('Switch chat model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gaâmtachi').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.byType(WChatLive), findsOneWidget);

    await tester.tap(find.byTooltip('Switch chat model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI Advisor'));
    await tester.pumpAndSettle();

    expect(store.petSessionActive, isFalse);
    expect(store.llm, isNull);
    expect(store.rag, isNull);
    expect(engine.disposeCalls, 1);
    expect(knowledge.closeCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  testWidgets('popping back to FAQ retains Pet resources', (tester) async {
    final engine = _FakeEngine();
    final knowledge = _FakeKnowledge();
    final store = AppStore(seedDemo: false);

    await tester.pumpWidget(
      GaamtachiApp(store: store, initialRoute: R.ask, webFrame: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(WTabs).last, matching: find.text('Chat')),
    );
    await tester.pumpAndSettle();

    store
      ..llm = engine
      ..rag = knowledge
      ..beginPetSession();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.byType(FaqContent), findsOneWidget);
    expect(store.petSessionActive, isTrue);
    expect(store.llm, same(engine));
    expect(engine.disposeCalls, 0);
    expect(knowledge.closeCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}

class _FakeEngine implements LocalLlmEngine {
  final Completer<String> output = Completer<String>();
  final Completer<void> completeStarted = Completer<void>();
  int stopCalls = 0;
  int disposeCalls = 0;
  bool _isLoaded = true;

  @override
  LlmBackendType get backendType => LlmBackendType.llamaCpp;

  @override
  bool get isLoaded => _isLoaded;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {}

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) => const Stream<String>.empty();

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) {
    if (!completeStarted.isCompleted) completeStarted.complete();
    return output.future;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _isLoaded = false;
  }
}

class _FakeKnowledge extends RagKnowledgeService {
  int closeCalls = 0;

  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async => [
    const RagChunk(
      id: 1,
      title: 'PrEP guidance',
      source: 'guideline',
      heading: 'PrEP',
      content: 'Verified guidance for PrEP.',
      score: 0.99,
    ),
  ];

  @override
  Future<void> close() async {
    closeCalls++;
  }
}
