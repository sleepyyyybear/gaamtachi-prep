import 'dart:async';
import 'dart:io';

import 'package:llamadart/llamadart.dart';

import 'device_profile.dart';
import 'local_llm_engine.dart';

/// [LocalLlmEngine] implementation powered by `llama.cpp` through `llamadart`.
class LlamaCppEngine implements LocalLlmEngine {
  LlamaCppEngine({
    this.contextSize = 2048,
    this.gpuLayers = 0,
    this.numberOfThreads = 2,
  });

  final int contextSize;
  final int gpuLayers;
  final int numberOfThreads;

  LlamaEngine? _engine;
  bool _disposed = false;

  @override
  LlmBackendType get backendType => LlmBackendType.llamaCpp;

  @override
  bool get isLoaded => _engine != null && !_disposed;

  @override
  Future<void> initialize({
    required String modelPath,
    Map<String, dynamic> config = const {},
  }) async {
    if (!await File(modelPath).exists()) {
      throw StateError('Model file not found at $modelPath');
    }

    final ctx = (config['contextSize'] as int?) ?? contextSize;
    final gpu = (config['gpuLayers'] as int?) ?? gpuLayers;
    final threads = (config['numberOfThreads'] as int?) ?? numberOfThreads;

    _engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(modelPath)),
      params: ModelParams(
        contextSize: ctx,
        gpuLayers: gpu,
        numberOfThreads: threads,
      ),
    );
    _disposed = false;
  }

  LlamaChatRole _mapRole(LlmChatRole role) {
    switch (role) {
      case LlmChatRole.system:
        return LlamaChatRole.system;
      case LlmChatRole.user:
        return LlamaChatRole.user;
      case LlmChatRole.assistant:
        return LlamaChatRole.assistant;
    }
  }

  List<LlamaChatMessage> _mapMessages(List<LlmChatMessage> messages) {
    return messages
        .map(
          (m) => LlamaChatMessage.fromText(
            role: _mapRole(m.role),
            text: m.text,
          ),
        )
        .toList();
  }

  @override
  Stream<String> generate(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async* {
    final engine = _engine;
    if (engine == null || _disposed) {
      throw StateError('LlamaCppEngine is not loaded.');
    }

    final llamaMessages = _mapMessages(messages);
    final genParams = GenerationParams(
      maxTokens: params.maxTokens,
      temp: params.temperature,
      topK: params.topK,
      topP: params.topP,
      minP: params.minP,
      presencePenalty: params.presencePenalty,
      seed: params.seed,
    );

    // Yield completion chunk
    final text = await engine
        .create(
          llamaMessages,
          params: genParams,
          enableThinking: params.enableThinking,
        )
        .text();
    yield text;
  }

  @override
  Future<String> complete(
    List<LlmChatMessage> messages, {
    LlmGenerationParams params = const LlmGenerationParams(),
  }) async {
    final engine = _engine;
    if (engine == null || _disposed) {
      throw StateError('LlamaCppEngine is not loaded.');
    }

    final llamaMessages = _mapMessages(messages);
    final genParams = GenerationParams(
      maxTokens: params.maxTokens,
      temp: params.temperature,
      topK: params.topK,
      topP: params.topP,
      minP: params.minP,
      presencePenalty: params.presencePenalty,
      seed: params.seed,
    );

    return await engine
        .create(
          llamaMessages,
          params: genParams,
          enableThinking: params.enableThinking,
        )
        .text();
  }

  @override
  Future<void> stop() async {
    // llama.cpp execution is currently synchronous per batch turn.
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      await engine.dispose();
    }
  }
}
