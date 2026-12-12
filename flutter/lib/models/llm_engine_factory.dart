import 'dart:async';

import 'device_profile.dart';
import 'llama_cpp_engine.dart';
import 'local_llm_engine.dart';
import 'native_platform_llm_engine.dart';
import '../services/model_download_service_contract.dart';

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
    ModelDownloadCancellation? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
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
      await _initialize(
        primaryEngine,
        modelPath: modelPath,
        config: config,
        cancellation: cancellation,
      );
      return primaryEngine;
    } catch (_) {
      if (cancellation?.isCancelled == true) {
        throw const ModelDownloadCancelledException();
      }

      // Clean up failed engine
      try {
        await primaryEngine.dispose();
      } catch (_) {
        // A missing native plugin must not prevent the GGUF fallback.
      }

      if (cancellation?.isCancelled == true) {
        throw const ModelDownloadCancelledException();
      }

      // If already using llamaCpp or fallback disabled, rethrow or return null
      if (primaryEngine.backendType == LlmBackendType.llamaCpp ||
          !fallbackToLlamaCpp ||
          ggufFallbackModelPath == null) {
        rethrow;
      }

      // Fallback to llama.cpp GGUF
      final fallbackEngine = customLlamaEngine ?? LlamaCppEngine();
      await _initialize(
        fallbackEngine,
        modelPath: ggufFallbackModelPath,
        config: config,
        cancellation: cancellation,
      );
      return fallbackEngine;
    }
  }

  static Future<void> _initialize(
    LocalLlmEngine engine, {
    required String modelPath,
    required Map<String, dynamic> config,
    required ModelDownloadCancellation? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final Future<void> initialization;
    if (cancellation != null && engine is CancellableLocalLlmEngine) {
      initialization = (engine as CancellableLocalLlmEngine)
          .initializeCancellable(
            modelPath: modelPath,
            config: config,
            cancellation: cancellation.abortTrigger,
          );
    } else {
      initialization = engine.initialize(modelPath: modelPath, config: config);
    }

    if (cancellation == null) {
      await initialization;
      return;
    }

    try {
      await Future.any<void>([
        initialization,
        cancellation.abortTrigger.then<void>(
          (_) => throw const ModelDownloadCancelledException(),
        ),
      ]);
    } catch (_) {
      if (cancellation.isCancelled) {
        unawaited(_disposeAfterInitialization(initialization, engine));
        throw const ModelDownloadCancelledException();
      }
      rethrow;
    }

    if (cancellation.isCancelled) {
      await engine.dispose();
      throw const ModelDownloadCancelledException();
    }
  }

  static Future<void> _disposeAfterInitialization(
    Future<void> initialization,
    LocalLlmEngine engine,
  ) async {
    try {
      await initialization;
    } catch (_) {}
    try {
      await engine.dispose();
    } catch (_) {}
  }
}
