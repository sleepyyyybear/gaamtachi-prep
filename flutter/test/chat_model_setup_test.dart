import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/rag_knowledge_service.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/chat.dart';

Widget host(AppStore store, Widget child) => StoreScope(
  store: store,
  child: LangScope(
    lang: AppLang.en,
    child: MaterialApp(home: child),
  ),
);

AppStore setupStore() => AppStore(
  seedDemo: false,
  deviceProfile: const DeviceProfile(
    platform: DevicePlatformKind.linux,
    totalMemoryMb: 8192,
    hasArmDotProd: true,
  ),
  modelManifestJson: '{}',
  installModelBundle: () async {},
  isModelBundleInstalled: () async => true,
);

void main() {
  setUp(() => L10n.lang = AppLang.en);

  test(
    'resolves inference eligibility from the shared profile without setup',
    () {
      var setupAttempts = 0;
      final disabledProfile = DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 4096,
        hasArmDotProd: false,
      );
      final disabledStore = AppStore(
        seedDemo: false,
        deviceProfile: disabledProfile,
        installModelBundle: () async => setupAttempts++,
        isModelBundleInstalled: () async {
          setupAttempts++;
          return true;
        },
      );

      expect(identical(disabledStore.deviceProfile, disabledProfile), isTrue);
      expect(disabledStore.inferenceBackend, LlmBackendType.disabled);
      expect(setupAttempts, 0);

      final availableProfile = DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 8192,
        hasArmDotProd: true,
      );
      final availableStore = AppStore(
        seedDemo: false,
        deviceProfile: availableProfile,
        installModelBundle: () async => setupAttempts++,
        isModelBundleInstalled: () async {
          setupAttempts++;
          return true;
        },
      );

      expect(identical(availableStore.deviceProfile, availableProfile), isTrue);
      expect(availableStore.inferenceBackend, LlmBackendType.llamaCpp);
      expect(setupAttempts, 0);
      disabledStore.dispose();
      availableStore.dispose();
    },
  );

  testWidgets('starts setup only after selecting Pet and gates chat until ready', (
    tester,
  ) async {
    final store = setupStore();
    final modelsReady = Completer<bool>();
    var bundleVerified = false;
    var modelSetupStarted = false;

    await tester.pumpWidget(
      host(
        store,
        AdvisorChatScreen(
          installBundle: (_) async => bundleVerified = true,
          prepareModels: (_) async {
            modelSetupStarted = true;
            return modelsReady.future;
          },
          verifyModels: (_) async => true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(bundleVerified, isFalse);
    expect(modelSetupStarted, isFalse);
    expect(find.byType(WChatLive), findsOneWidget);
    expect(find.byType(WInputBar), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(WTabs).last,
        matching: find.text('Gaâmtachi'),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(bundleVerified, isTrue);
    expect(modelSetupStarted, isTrue);
    expect(find.byType(WChatLive), findsNothing);
    expect(find.byType(WInputBar), findsNothing);

    modelsReady.complete(true);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.byType(WChatLive), findsOneWidget);
    expect(find.byType(WInputBar), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    store.dispose();
  });

  testWidgets('keeps chat gated after failure and reveals it after retry', (
    tester,
  ) async {
    final store = setupStore();
    var attempts = 0;
    await tester.pumpWidget(
      host(
        store,
        AdvisorChatScreen(
          prepareModels: (_) async => ++attempts > 1,
          verifyModels: (_) async => true,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(WTabs).last,
        matching: find.text('Gaâmtachi'),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(WChatLive), findsNothing);
    expect(find.byType(WInputBar), findsNothing);

    await tester.ensureVisible(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(attempts, 2);
    expect(find.byType(WChatLive), findsOneWidget);
    expect(find.byType(WInputBar), findsOneWidget);
    store.dispose();
  });

  testWidgets('loads already provisioned models without downloading again', (
    tester,
  ) async {
    final store = _ProvisionedStore();
    await tester.pumpWidget(host(store, const AdvisorChatScreen()));
    await tester.pump();
    expect(store.provisionChecks, 0);
    expect(store.provisionedLoads, 0);
    await tester.tap(
      find.descendant(
        of: find.byType(WTabs).last,
        matching: find.text('Gaâmtachi'),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(store.provisionChecks, greaterThan(0));
    expect(store.provisionedLoads, 1);
    expect(store.downloadAttempts, 0);
    expect(find.byType(WChatLive), findsOneWidget);
    expect(find.byType(WInputBar), findsOneWidget);
    store.dispose();
  });

  testWidgets('unsupported devices hide Pet and keep Advisor available', (
    tester,
  ) async {
    var setupAttempted = false;
    final store = AppStore(
      seedDemo: false,
      deviceProfile: const DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 4096,
        hasArmDotProd: false,
      ),
    );
    await tester.pumpWidget(
      host(
        store,
        AdvisorChatScreen(
          installBundle: (_) async => setupAttempted = true,
          prepareModels: (_) async {
            setupAttempted = true;
            return true;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(setupAttempted, isFalse);
    expect(find.text('AI Advisor'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WTabs).last,
        matching: find.text('Gaâmtachi'),
      ),
      findsNothing,
    );
    expect(find.byType(WChatLive), findsOneWidget);
    expect(find.byType(WInputBar), findsOneWidget);
    store.dispose();
  });
}

class _ProvisionedStore extends AppStore {
  _ProvisionedStore()
    : super(
        seedDemo: false,
        deviceProfile: const DeviceProfile(
          platform: DevicePlatformKind.linux,
          totalMemoryMb: 8192,
        ),
        modelManifestJson: '{}',
        installModelBundle: () async {},
        isModelBundleInstalled: () async => true,
      );

  int provisionChecks = 0;
  int provisionedLoads = 0;
  int downloadAttempts = 0;

  @override
  Future<bool> checkModelsProvisioned() async {
    provisionChecks++;
    return true;
  }

  @override
  Future<void> loadProvisionedModels() async {
    provisionedLoads++;
    useModels(llm: _LoadedLlm(), rag: _LoadedRag());
  }

  @override
  Future<bool> downloadAndLoadModels({
    String? repo,
    String? branch,
    Map<String, String>? customFileUrls,
  }) async {
    downloadAttempts++;
    return false;
  }
}

class _LoadedLlm implements LocalLlmEngine {
  @override
  LlmBackendType get backendType => LlmBackendType.mlxSwift;

  @override
  bool get isLoaded => true;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {}

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async => '';

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async* {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

class _LoadedRag implements RagKnowledgeService {
  @override
  Future<List<RagChunk>> search({
    required String query,
    int topK = 3,
    int candidateLimit = 40,
    double minScore = 0.65,
    String? categoryFilter,
  }) async => [];

  @override
  Future<void> close() async {}
}
