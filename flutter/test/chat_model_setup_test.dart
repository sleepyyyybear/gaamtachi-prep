import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/model_download_service_platform.dart';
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

Future<void> choosePet(WidgetTester tester, {bool confirm = true}) async {
  await tester.tap(find.byTooltip('Switch chat model'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Gaâmtachi').last);
  await tester.pumpAndSettle();
  if (confirm) {
    await tester.tap(find.text('Yes'));
    await tester.pump();
    await tester.pump();
  }
}

AppStore setupStore({
  ModelDownloadServicePort? modelDownloader,
  DeviceProfile? deviceProfile,
}) => AppStore(
  seedDemo: false,
  deviceProfile:
      deviceProfile ??
      const DeviceProfile(
        platform: DevicePlatformKind.linux,
        totalMemoryMb: 8192,
        hasArmDotProd: true,
      ),
  modelManifestJson: '{}',
  modelDownloader: modelDownloader,
  installModelBundle: () async {},
  isModelBundleInstalled: () async => true,
);

void main() {
  setUp(() => L10n.lang = AppLang.en);

  testWidgets('Advisor composer remains text-based without an app mic', (
    tester,
  ) async {
    final store = setupStore();

    await tester.pumpWidget(host(store, const AdvisorChatScreen()));

    expect(find.byTooltip('Switch chat model'), findsOneWidget);
    expect(find.byTooltip('Voice input'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    store.dispose();
  });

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

  test('web cannot run Pet chat even with an eligible device profile', () {
    const webProfile = DeviceProfile(
      platform: DevicePlatformKind.other,
      totalMemoryMb: 8192,
    );

    expect(webProfile.isSupportedForLlm, isTrue);
    expect(webProfile.isSupportedForPetChat(isWeb: true), isFalse);
  });

  testWidgets('hides Pet and blocks the model switch when unavailable', (
    tester,
  ) async {
    final unsupportedProfile = const DeviceProfile(
      platform: DevicePlatformKind.android,
      totalMemoryMb: 4096,
      hasArmDotProd: true,
    );
    final store = setupStore(deviceProfile: unsupportedProfile);
    await tester.pumpWidget(host(store, const AdvisorChatScreen()));
    await tester.pump();

    expect(store.supportsPetChat, isFalse);
    expect(find.byTooltip('Switch chat model'), findsNothing);
    expect(find.text('🐶'), findsNothing);
    expect(find.byType(WChatLive), findsOneWidget);

    store.beginPetSession();
    expect(store.petSessionActive, isFalse);
    expect(await store.downloadAndLoadModels(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  testWidgets(
    'starts setup only after selecting Pet and gates chat until ready',
    (tester) async {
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

      await choosePet(tester, confirm: false);

      expect(find.text('Set up Gaâmtachi chat?'), findsOneWidget);
      expect(bundleVerified, isFalse);
      expect(modelSetupStarted, isFalse);

      await tester.tap(find.text('Yes'));
      await tester.pump();
      await tester.pump();

      expect(bundleVerified, isTrue);
      expect(modelSetupStarted, isTrue);
      expect(find.byType(WChatLive), findsNothing);
      expect(find.byType(WInputBar), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(
        find.text('Verify and unpack the knowledge bundle'),
        findsOneWidget,
      );
      expect(
        find.text('Download and verify the language models'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      modelsReady.complete(true);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(find.byType(WChatLive), findsOneWidget);
      expect(find.byType(WInputBar), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
      store.dispose();
    },
  );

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
    await choosePet(tester);
    await tester.pumpAndSettle();

    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(WChatLive), findsNothing);
    expect(find.byType(WInputBar), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);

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
    await choosePet(tester);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(store.provisionChecks, greaterThan(0));
    expect(store.provisionedLoads, 1);
    expect(store.downloadAttempts, 0);
    expect(find.text('Loading verified models…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    store.finishLoading.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();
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
    expect(find.text('🤖'), findsNothing);
    expect(find.byTooltip('Switch chat model'), findsNothing);
    expect(find.text('AI Advisor'), findsNothing);
    expect(find.text('On-device • private & offline'), findsNothing);
    expect(find.byType(WChatLive), findsOneWidget);
    expect(find.byType(WInputBar), findsOneWidget);
    store.dispose();
  });

  testWidgets('canceling Pet setup leaves Advisor active', (tester) async {
    final store = setupStore();
    var setupAttempted = false;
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

    await choosePet(tester, confirm: false);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(store.petSessionActive, isFalse);
    expect(setupAttempted, isFalse);
    expect(find.byType(WChatLive), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    store.dispose();
  });

  testWidgets('stops model download and returns to Advisor', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final downloader = _BlockingModelDownloader();
    final store = setupStore(modelDownloader: downloader);
    await tester.pumpWidget(host(store, const AdvisorChatScreen()));
    await tester.pump();

    await choosePet(tester);
    await downloader.started.future;
    await tester.pump();

    final stopButton = find.text('Stop');
    expect(stopButton, findsOneWidget);
    await tester.tap(stopButton);
    await tester.pumpAndSettle();

    expect(downloader.cancellation?.isCancelled, isTrue);
    expect(store.petSessionActive, isFalse);
    expect(store.isDownloadingModel, isFalse);
    expect(find.text('🤖'), findsOneWidget);
    expect(find.byType(WChatLive), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    store.dispose();
  });

  testWidgets('switches back to Advisor from Pet chat', (tester) async {
    final store = setupStore();
    await tester.pumpWidget(
      host(
        store,
        AdvisorChatScreen(
          prepareModels: (_) async => true,
          verifyModels: (_) async => true,
        ),
      ),
    );
    await tester.pump();
    await choosePet(tester);
    await tester.pumpAndSettle();

    expect(store.petSessionActive, isTrue);
    expect(find.text('🐶'), findsOneWidget);

    await tester.tap(find.byTooltip('Switch chat model'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI Advisor'));
    await tester.pumpAndSettle();

    expect(store.petSessionActive, isFalse);
    expect(find.text('🤖'), findsOneWidget);
    expect(find.byType(WChatLive), findsOneWidget);
    store.dispose();
  });
}

class _BlockingModelDownloader implements ModelDownloadServicePort {
  final Completer<void> started = Completer<void>();
  ModelDownloadCancellation? cancellation;

  @override
  Future<bool> isProvisioned() async => false;

  @override
  Future<void> provisionModels({
    String? repo,
    String? branch,
    String? manifestJson,
    Map<String, String>? customFileUrls,
    void Function(ModelDownloadProgress progress)? onProgress,
    ModelDownloadCancellation? cancellation,
  }) async {
    this.cancellation = cancellation;
    started.complete();
    cancellation!.throwIfCancelled();
    await cancellation.abortTrigger;
    cancellation.throwIfCancelled();
  }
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
  final Completer<void> finishLoading = Completer<void>();

  @override
  Future<bool> checkModelsProvisioned() async {
    provisionChecks++;
    return true;
  }

  @override
  Future<void> loadProvisionedModels() async {
    provisionedLoads++;
    await finishLoading.future;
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
