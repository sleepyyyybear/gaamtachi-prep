import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/llm_engine_factory.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';
import 'package:gaamtachi/services/model_download_service_contract.dart';

class FakeLlmEngine implements LocalLlmEngine {
  FakeLlmEngine({
    required this.backendType,
    this.shouldFailInit = false,
    this.shouldFailDispose = false,
  });

  @override
  final LlmBackendType backendType;
  final bool shouldFailInit;
  final bool shouldFailDispose;

  bool _isLoaded = false;
  bool _disposed = false;
  int initializeCalls = 0;

  @override
  bool get isLoaded => _isLoaded && !_disposed;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
    initializeCalls++;
    if (shouldFailInit) {
      throw StateError('Simulated native init failure');
    }
    _isLoaded = true;
  }

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async* {
    yield 'Hello ';
    yield 'world!';
  }

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async {
    return 'Hello world!';
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    if (shouldFailDispose) {
      throw StateError('Simulated dispose failure');
    }
    _disposed = true;
    _isLoaded = false;
  }
}

void main() {
  group('DeviceProfiler & Profile resolution', () {
    test('web device profile resolves to an unsupported platform', () {
      if (kIsWeb) {
        expect(DeviceProfiler.current().platform, DevicePlatformKind.other);
      }
    });

    test(
      'iPhone 16 Pro (8GB RAM, Neural Engine) selects Core ML by default',
      () {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.ios,
          totalMemoryMb: 8192,
          socModel: 'Apple A18 Pro',
          hasNeuralEngine: true,
        );

        final backend = DeviceProfiler.resolveBackend(
          profile,
          preferEfficiency: true,
        );
        expect(backend, LlmBackendType.coreMl);
      },
    );

    test('iPhone 16 Pro with preferEfficiency=false selects MLX Swift', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 8192,
        socModel: 'Apple A18 Pro',
        hasNeuralEngine: true,
      );

      final backend = DeviceProfiler.resolveBackend(
        profile,
        preferEfficiency: false,
      );
      expect(backend, LlmBackendType.mlxSwift);
    });

    test('iPhone 12 (4GB RAM, Apple A14 Bionic) falls back to llama.cpp', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 4096,
        socModel: 'Apple A14 Bionic',
        hasNeuralEngine: true,
      );

      final backend = DeviceProfiler.resolveBackend(profile);
      expect(backend, LlmBackendType.llamaCpp);
    });

    test(
      'Pre-iPhone 12 (Apple A13 Bionic / iPhone 11, 4GB RAM) is disabled',
      () {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.ios,
          totalMemoryMb: 4096,
          socModel: 'Apple A13 Bionic',
          hasNeuralEngine: true,
        );

        expect(profile.isSupportedForLlm, isFalse);
        expect(DeviceProfiler.resolveBackend(profile), LlmBackendType.disabled);
      },
    );

    test('Low-end iPhone / iPad (<3.8GB RAM) is disabled to prevent OOM', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 3000,
      );

      final backend = DeviceProfiler.resolveBackend(profile);
      expect(backend, LlmBackendType.disabled);
    });

    test(
      'Flagship Android (Snapdragon 8 Gen 3, 12GB RAM, NPU) selects LiteRT-LM',
      () {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.android,
          totalMemoryMb: 12288,
          socModel: 'Snapdragon 8 Gen 3',
          hasNpu: true,
        );

        final backend = DeviceProfiler.resolveBackend(profile);
        expect(backend, LlmBackendType.liteRtLm);
      },
    );

    test(
      'Mid-range Android (6GB RAM, ARMv8.2+ dotprod, no NPU) falls back to llama.cpp',
      () {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.android,
          totalMemoryMb: 6144,
          socModel: 'Snapdragon 7s Gen 2',
          hasNpu: false,
          hasArmDotProd: true,
        );

        final backend = DeviceProfiler.resolveBackend(profile);
        expect(backend, LlmBackendType.llamaCpp);
      },
    );

    test(
      'Android without ARMv8.2+ dotprod (even with 8GB RAM) is disabled',
      () {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.android,
          totalMemoryMb: 8192,
          hasNpu: true,
          hasArmDotProd: false,
        );

        expect(profile.isSupportedForLlm, isFalse);
        expect(DeviceProfiler.resolveBackend(profile), LlmBackendType.disabled);
      },
    );

    test('Android with <6GB RAM (e.g. 4GB) is disabled to prevent OOM', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 4096,
        hasNpu: true,
      );

      expect(profile.hasSufficientMemory, isFalse);
      expect(DeviceProfiler.resolveBackend(profile), LlmBackendType.disabled);
    });

    test('forceLlamaCpp overrides native on flagship hardware', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 8192,
        hasNeuralEngine: true,
      );

      final backend = DeviceProfiler.resolveBackend(
        profile,
        forceLlamaCpp: true,
      );
      expect(backend, LlmBackendType.llamaCpp);
    });
  });

  group('LlmEngineFactory', () {
    test('returns null when profile is disabled', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 2048,
      );

      final engine = LlmEngineFactory.createEngine(profile);
      expect(engine, isNull);
    });

    test('returns native engine for supported flagship', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 8192,
        hasNeuralEngine: true,
      );

      final fakeNative = FakeLlmEngine(backendType: LlmBackendType.coreMl);
      final engine = LlmEngineFactory.createEngine(
        profile,
        customNativeEngine: fakeNative,
      );

      expect(engine, isNotNull);
      expect(engine!.backendType, LlmBackendType.coreMl);
    });

    test(
      'falls back when disposing a failed native engine also throws',
      () async {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.ios,
          totalMemoryMb: 8192,
          hasNeuralEngine: true,
        );
        final native = FakeLlmEngine(
          backendType: LlmBackendType.coreMl,
          shouldFailInit: true,
          shouldFailDispose: true,
        );
        final fallback = FakeLlmEngine(backendType: LlmBackendType.llamaCpp);

        final loaded = await LlmEngineFactory.loadWithFallback(
          profile: profile,
          modelPath: '/models/VisionPsy2-850M-q4_k_m-imat.gguf',
          ggufFallbackModelPath: '/models/VisionPsy2-850M-q4_k_m-imat.gguf',
          customNativeEngine: native,
          customLlamaEngine: fallback,
        );

        expect(loaded, same(fallback));
        expect(loaded!.isLoaded, isTrue);
      },
    );

    test(
      'forces GGUF loads through llama.cpp instead of native plugins',
      () async {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.android,
          totalMemoryMb: 12288,
          hasNpu: true,
        );
        final native = FakeLlmEngine(
          backendType: LlmBackendType.liteRtLm,
          shouldFailInit: true,
        );
        final llama = FakeLlmEngine(backendType: LlmBackendType.llamaCpp);

        final loaded = await LlmEngineFactory.loadWithFallback(
          profile: profile,
          modelPath: '/models/VisionPsy2-850M-q4_k_m-imat.gguf',
          ggufFallbackModelPath: '/models/VisionPsy2-850M-q4_k_m-imat.gguf',
          forceLlamaCpp: true,
          customNativeEngine: native,
          customLlamaEngine: llama,
        );

        expect(loaded, same(llama));
        expect(native.initializeCalls, 0);
        expect(llama.initializeCalls, 1);
        expect(loaded!.isLoaded, isTrue);
      },
    );

    test(
      'cancels a pending native load and disposes it when it finishes',
      () async {
        const profile = DeviceProfile(
          platform: DevicePlatformKind.android,
          totalMemoryMb: 12288,
          hasNpu: true,
        );
        final engine = _PendingLlmEngine();
        final cancellation = ModelDownloadCancellation();
        final loading = LlmEngineFactory.loadWithFallback(
          profile: profile,
          modelPath: '/models/model.gguf',
          forceLlamaCpp: true,
          customLlamaEngine: engine,
          cancellation: cancellation,
        );

        await engine.initializationStarted.future;
        cancellation.cancel();

        await expectLater(
          loading,
          throwsA(isA<ModelDownloadCancelledException>()),
        );
        expect(engine.disposeCalls, 0);

        engine.finishInitialization.complete();
        await engine.disposed.future;
        expect(engine.disposeCalls, 1);
        expect(engine.isLoaded, isFalse);
      },
    );

    test('LlmChatMessage and LlmGenerationParams serialize properly', () {
      final msg = LlmChatMessage.user('Tell me about Gamata');
      expect(msg.toJson(), {'role': 'user', 'text': 'Tell me about Gamata'});

      const params = LlmGenerationParams(maxTokens: 64, temperature: 0.5);
      expect(params.toJson()['max_tokens'], 64);
      expect(params.toJson()['temperature'], 0.5);
      expect(params.toJson()['top_k'], 20);
      expect(params.toJson()['top_p'], 0.8);
      expect(params.toJson()['min_p'], 0.0);
      expect(params.toJson()['presence_penalty'], 1.5);
      expect(const LlmGenerationParams().toJson()['enable_thinking'], isFalse);
      expect(
        const LlmGenerationParams(
          enableThinking: true,
        ).toJson()['enable_thinking'],
        isTrue,
      );
      expect(const LlmGenerationParams().toJson()['temperature'], 0.7);
    });

    test('Fake engine completes and generates text properly', () async {
      final fake = FakeLlmEngine(backendType: LlmBackendType.coreMl);
      await fake.initialize(modelPath: '/fake/path');
      expect(fake.isLoaded, isTrue);

      final response = await fake.complete([LlmChatMessage.user('Hi')]);
      expect(response, 'Hello world!');

      final chunks = await fake.generate([LlmChatMessage.user('Hi')]).toList();
      expect(chunks.join(), 'Hello world!');

      await fake.dispose();
      expect(fake.isLoaded, isFalse);
    });
  });
}

class _PendingLlmEngine implements LocalLlmEngine {
  final Completer<void> initializationStarted = Completer<void>();
  final Completer<void> finishInitialization = Completer<void>();
  final Completer<void> disposed = Completer<void>();
  bool _isLoaded = false;
  int disposeCalls = 0;

  @override
  LlmBackendType get backendType => LlmBackendType.llamaCpp;

  @override
  bool get isLoaded => _isLoaded;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
    initializationStarted.complete();
    await finishInitialization.future;
    _isLoaded = true;
  }

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async* {}

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async => '';

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    disposeCalls++;
    _isLoaded = false;
    if (!disposed.isCompleted) disposed.complete();
  }
}
