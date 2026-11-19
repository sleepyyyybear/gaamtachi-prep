import '../services/embedding_model.dart';
import 'onnx_runner.dart';
import 'qwen3_model2vec_tokenizer.dart';

/// Static Model2Vec embeddings distilled from Qwen3-Embedding-0.6B.
///
/// The ONNX graph performs weighted mean pooling and L2 normalization. It accepts flattened
/// token ids and bag offsets, adds no BOS/EOS tokens, and returns a 256-dimensional vector.
class Qwen3Model2VecEmbedding implements EmbeddingModel {
  static const String modelId =
      'futur/Qwen3-Embedding-0.6B-model2vec-onnx@a3f60a85a2570e7976ea7f2d6505ad3e5152a96f';
  static const int embeddingDimensions = 256;

  Qwen3Model2VecEmbedding({
    required this.runner,
    required this.tokenizer,
    this.maxTokens = 512,
    this.dims = embeddingDimensions,
  }) : assert(maxTokens > 0);

  final ModelRunner runner;
  final Qwen3Model2VecTokenizer tokenizer;
  final int maxTokens;

  @override
  String get id => modelId;

  @override
  final int dims;

  ({List<int> ids, List<int> offsets}) prepare(String text) {
    final encoded = tokenizer.encode(text);
    final ids =
        encoded.length > maxTokens ? encoded.sublist(0, maxTokens) : encoded;
    return (ids: ids, offsets: [0]);
  }

  @override
  Future<List<double>?> embed(String text) async {
    if (text.trim().isEmpty) return null;
    final input = prepare(text);
    if (input.ids.isEmpty) return null;
    final output = await runner.run({
      'input_ids': ModelTensor.ofInts([input.ids.length], input.ids),
      'offsets': ModelTensor.ofInts([1], input.offsets),
    });
    final vector = output['embeddings'];
    if (vector == null || vector.length < dims) return null;
    return [for (final value in vector.data.take(dims)) value.toDouble()];
  }
}
