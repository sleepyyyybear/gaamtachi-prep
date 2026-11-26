import 'package:llamadart/llamadart.dart';

import '../services/embedding_model.dart';

/// Abstract contract for an engine capable of computing vector embeddings.
abstract interface class EmbeddingEngineContract {
  Future<List<double>> embed(String text, {bool normalize = true});
  Future<void> dispose();
}

/// Adapter connecting [LlamaEngine] to [EmbeddingEngineContract].
class LlamaDartEngineAdapter implements EmbeddingEngineContract {
  LlamaDartEngineAdapter(this.llamaEngine);

  final LlamaEngine llamaEngine;

  @override
  Future<List<double>> embed(String text, {bool normalize = true}) {
    return llamaEngine.embed(text, normalize: normalize);
  }

  @override
  Future<void> dispose() {
    return llamaEngine.dispose();
  }
}

/// [EmbeddingModel] implementation powered by `llamadart` (`llama.cpp`).
///
/// Executes GGUF-quantized dense embedding models (e.g., EmbeddingGemma 2)
/// natively in C++, performing tokenization, transformer forward pass, mean pooling,
/// and L2-normalization natively on-device.
class LlamaEmbeddingModel implements EmbeddingModel {
  LlamaEmbeddingModel({
    required this.engine,
    this.modelId = 'google/embeddinggemma-2',
    this.dims = 768,
  });

  /// Factory loading a GGUF embedding model directly using `llamadart`.
  static Future<LlamaEmbeddingModel> load({
    required String modelPath,
    String modelId = 'google/embeddinggemma-2',
    int dims = 768,
    int contextSize = 512,
    int gpuLayers = 0,
    int threads = 2,
  }) async {
    final engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(modelPath)),
      params: ModelParams(
        contextSize: contextSize,
        gpuLayers: gpuLayers,
        numberOfThreads: threads,
      ),
    );
    return LlamaEmbeddingModel(
      engine: LlamaDartEngineAdapter(engine),
      modelId: modelId,
      dims: dims,
    );
  }

  final EmbeddingEngineContract engine;

  final String modelId;

  @override
  String get id => modelId;

  @override
  final int dims;

  /// Formats text with EmbeddingGemma 2's retrieval prompt.
  static String formatText(String text, {bool isQuery = true}) {
    final trimmed = text.trim();
    if (isQuery && trimmed.startsWith('task: search result | query: ')) {
      return trimmed;
    }
    if (!isQuery && trimmed.startsWith('title: ') && trimmed.contains(' | text: ')) {
      return trimmed;
    }
    return isQuery
        ? 'task: search result | query: $trimmed'
        : 'title: none | text: $trimmed';
  }

  /// Embeds [text] into a normalized 768-dimensional vector.
  /// By default, [isQuery] is true for search queries.
  /// Set [isQuery] to false when generating embeddings for reference FAQ passages.
  @override
  Future<List<double>?> embed(String text, {bool isQuery = true}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;

    final formatted = formatText(trimmed, isQuery: isQuery);
    final vector = await engine.embed(formatted, normalize: true);
    if (vector.isEmpty) return null;

    return vector.length > dims ? vector.sublist(0, dims) : vector;
  }

  Future<void> dispose() async {
    await engine.dispose();
  }
}
