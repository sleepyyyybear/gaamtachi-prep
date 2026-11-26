import 'device_profile.dart';
import 'llama_cpp_engine.dart';
import 'local_llm_engine.dart';
import 'native_platform_llm_engine.dart';

/// Factory and coordinator to instantiate the best [LocalLlmEngine]
/// based on the evaluated [DeviceProfile].
class LlmEngineFactory {
  const LlmEngineFactory._();

  /// Creates a [LocalLlmEngine] instance tailored to [profile].
  ///
  /// * Returns `null` if [profile] resolves to [LlmBackendType.disabled].
  /// * If [forceLlamaCpp] is set, forces cross-platform GGUF execution.
  /// * Optional [customLlamaEngine] / [customNativeEngine] allow injecting
  ///   test fakes or custom runners.
  static LocalLlmEngine? createEngine(
    DeviceProfile profile, {
    bool preferEfficiency = true,
    bool forceLlamaCpp = false,
    LocalLlmEngine? customLlamaEngine,
    LocalLlmEngine? customNativeEngine,
  }) {
    final backend = DeviceProfiler.resolveBackend(
      profile,
      preferEfficiency: preferEfficiency,
      forceLlamaCpp: forceLlamaCpp,
    );

    switch (backend) {
      case LlmBackendType.coreMl:
      case LlmBackendType.mlxSwift:
      case LlmBackendType.liteRtLm:
        return customNativeEngine ??
            NativePlatformLlmEngine(backendType: backend);

      case LlmBackendType.llamaCpp:
        return customLlamaEngine ?? LlamaCppEngine();

      case LlmBackendType.disabled:
        return null;
    }
  }

  /// Attempts to initialize the primary engine resolved from [profile].
  /// If [forceLlamaCpp] is set, skips native backends and uses llama.cpp.
  /// If the native engine throws an error during initialization and
  /// [fallbackToLlamaCpp] is enabled, it automatically falls back to [LlamaCppEngine].
  static Future<LocalLlmEngine?> loadWithFallback({
    required DeviceProfile profile,
    required String modelPath,
    String? ggufFallbackModelPath,
    bool preferEfficiency = true,
    bool forceLlamaCpp = false,
    bool fallbackToLlamaCpp = true,
    Map<String, dynamic> config = const {},
    LocalLlmEngine? customLlamaEngine,
    LocalLlmEngine? customNativeEngine,
  }) async {
    final primaryEngine = createEngine(
      profile,
      preferEfficiency: preferEfficiency,
      forceLlamaCpp: forceLlamaCpp,
      customLlamaEngine: customLlamaEngine,
      customNativeEngine: customNativeEngine,
    );

    if (primaryEngine == null) {
      return null;
    }

    try {
      await primaryEngine.initialize(modelPath: modelPath, config: config);
      return primaryEngine;
    } catch (_) {
      // Clean up failed engine
      try {
        await primaryEngine.dispose();
      } catch (_) {
        // A missing native plugin must not prevent the GGUF fallback.
      }

      // If already using llamaCpp or fallback disabled, rethrow or return null
      if (primaryEngine.backendType == LlmBackendType.llamaCpp ||
          !fallbackToLlamaCpp ||
          ggufFallbackModelPath == null) {
        rethrow;
      }

      // Fallback to llama.cpp GGUF
      final fallbackEngine = customLlamaEngine ?? LlamaCppEngine();
      await fallbackEngine.initialize(
        modelPath: ggufFallbackModelPath,
        config: config,
      );
      return fallbackEngine;
    }
  }
}
