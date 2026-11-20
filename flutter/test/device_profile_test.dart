import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/models/llm_engine_factory.dart';
import 'package:gaamtachi/models/local_llm_engine.dart';

class FakeLlmEngine implements LocalLlmEngine {
  FakeLlmEngine({required this.backendType, this.shouldFailInit = false});

  @override
  final LlmBackendType backendType;
  final bool shouldFailInit;

  bool _isLoaded = false;
  bool _disposed = false;

  @override
  bool get isLoaded => _isLoaded && !_disposed;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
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
    _disposed = true;
    _isLoaded = false;
  }
}

void main() {
  group('DeviceProfiler & Profile resolution', () {
    test('iPhone 16 Pro (8GB RAM, Neural Engine) selects Core ML by default', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 8192,
        socModel: 'Apple A18 Pro',
        hasNeuralEngine: true,
      );

      final backend = DeviceProfiler.resolveBackend(profile, preferEfficiency: true);
      expect(backend, LlmBackendType.coreMl);
    });

    test('iPhone 16 Pro with preferEfficiency=false selects MLX Swift', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 8192,
        socModel: 'Apple A18 Pro',
        hasNeuralEngine: true,
      );

      final backend = DeviceProfiler.resolveBackend(profile, preferEfficiency: false);
      expect(backend, LlmBackendType.mlxSwift);
    });

    test('Older iPhone (4GB RAM, lacks flagship NE profile) falls back to llama.cpp', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 4096,
        socModel: 'Apple A13 Bionic',
        hasNeuralEngine: false,
      );

      final backend = DeviceProfiler.resolveBackend(profile);
      expect(backend, LlmBackendType.llamaCpp);
    });

    test('Low-end iPhone / iPad (<3.8GB RAM) is disabled to prevent OOM', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 3000,
      );

      final backend = DeviceProfiler.resolveBackend(profile);
      expect(backend, LlmBackendType.disabled);
    });

    test('Flagship Android (Snapdragon 8 Gen 3, 12GB RAM, NPU) selects LiteRT-LM', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 12288,
        socModel: 'Snapdragon 8 Gen 3',
        hasNpu: true,
      );

      final backend = DeviceProfiler.resolveBackend(profile);
      expect(backend, LlmBackendType.liteRtLm);
    });

    test('Mid-range Android (6GB RAM, no dedicated NPU) falls back to llama.cpp', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 6144,
        socModel: 'Snapdragon 7s Gen 2',
        hasNpu: false,
      );

      final backend = DeviceProfiler.resolveBackend(profile);
      expect(backend, LlmBackendType.llamaCpp);
    });

    test('forceLlamaCpp overrides native on flagship hardware', () {
      const profile = DeviceProfile(
        platform: DevicePlatformKind.ios,
        totalMemoryMb: 8192,
        hasNeuralEngine: true,
      );

      final backend = DeviceProfiler.resolveBackend(profile, forceLlamaCpp: true);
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

    test('LlmChatMessage and LlmGenerationParams serialize properly', () {
      final msg = LlmChatMessage.user('Tell me about Gamata');
      expect(msg.toJson(), {'role': 'user', 'text': 'Tell me about Gamata'});

      const params = LlmGenerationParams(maxTokens: 64, temperature: 0.5);
      expect(params.toJson()['max_tokens'], 64);
      expect(params.toJson()['temperature'], 0.5);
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
