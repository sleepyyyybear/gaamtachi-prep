import 'dart:math';

import '../services/embedding_model.dart';
import 'onnx_runner.dart';
import 'unigram_tokenizer.dart';

/// BGE-M3 (XLM-R based, 1024 numbers per text, English and Vietnamese) as an [EmbeddingModel].
///
/// Input: `<s>` tokens `</s>`, cut to [maxTokens]. Output: the model's own sentence vector if
/// the export has one (`sentence_embedding`, `dense_vecs`, `pooler_output`), otherwise the
/// first token of `last_hidden_state` (BGE-M3's dense vector is that token), then scaled to
/// length 1 so cosine similarity is a plain dot product.
class Bge3Embedding implements EmbeddingModel {
  Bge3Embedding({
    required this.runner,
    required this.tokenizer,
    this.maxTokens = 128,
    String modelId = 'BAAI/bge-m3',
    this.dims = 1024,
  }) : id = modelId;

  final ModelRunner runner;
  final UnigramTokenizer tokenizer;
  final int maxTokens;
  @override
  final String id;
  @override
  final int dims;

  static const List<String> _ready = ['sentence_embedding', 'dense_vecs', 'pooler_output'];

  /// The ids the model was trained with: `<s>` 0, `<pad>` 1, `</s>` 2 for XLM-R.
  late final int _bos = tokenizer.specialId(['<s>']) ?? 0;
  late final int _eos = tokenizer.specialId(['</s>']) ?? 2;

  /// What goes into the model for [text]: ids and attention mask. Exposed for tests.
  ({List<int> ids, List<int> mask}) prepare(String text) {
    var body = tokenizer.encode(text);
    if (body.length > maxTokens - 2) body = body.sublist(0, maxTokens - 2);
    final ids = [_bos, ...body, _eos];
    return (ids: ids, mask: List<int>.filled(ids.length, 1));
  }

  @override
  Future<List<double>?> embed(String text) async {
    if (text.trim().isEmpty) return null;
    final p = prepare(text);
    final n = p.ids.length;
    final out = await runner.run({
      'input_ids': ModelTensor.ofInts([1, n], p.ids),
      'attention_mask': ModelTensor.ofInts([1, n], p.mask),
    });
    List<double>? v;
    for (final name in _ready) {
      final t = out[name];
      if (t != null && t.length >= dims) {
        v = [for (final x in t.data.take(dims)) x.toDouble()];
        break;
      }
    }
    if (v == null) {
      final t = out['last_hidden_state'] ?? (out.isEmpty ? null : out.values.first);
      if (t == null || t.length < dims) return null;
      v = [for (final x in t.data.take(dims)) x.toDouble()]; // first token, batch of one
    }
    return normalise(v);
  }

  static List<double> normalise(List<double> v) {
    var s = 0.0;
    for (final x in v) {
      s += x * x;
    }
    final n = sqrt(s);
    if (n == 0) return v;
    return [for (final x in v) x / n];
  }
}
