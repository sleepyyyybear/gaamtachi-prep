import 'dart:math';

/// Turns text into a vector so that sentences with the same meaning land close together.
/// The real one is an on-device multilingual embedding model running on the phone; nothing
/// is sent anywhere. [embed] returns null when the model is not there or fails, and callers
/// treat that as "no second opinion", never as an error.
abstract class EmbeddingModel {
  /// Names the model and its version, so reference vectors made with a different one are
  /// never compared against it.
  String get id;
  int get dims;
  Future<List<double>?> embed(String text);
}

/// Used when no model file ships with the app: the second safety net is simply off.
class NoEmbeddingModel implements EmbeddingModel {
  const NoEmbeddingModel();
  @override
  String get id => 'none';
  @override
  int get dims => 0;
  @override
  Future<List<double>?> embed(String text) async => null;
}

/// Hashed bag of words. Only for tests and for trying the plumbing: it knows nothing about
/// meaning, only shared words.
class BagOfWordsEmbedding implements EmbeddingModel {
  const BagOfWordsEmbedding({this.dims = 256});
  @override
  final int dims;
  @override
  String get id => 'bag-of-words-$dims';

  @override
  Future<List<double>?> embed(String text) async {
    final v = List<double>.filled(dims, 0);
    for (final w in text.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))) {
      if (w.length < 2) continue;
      var h = 17;
      for (final c in w.codeUnits) {
        h = (h * 31 + c) & 0x7fffffff;
      }
      v[h % dims] += 1;
    }
    return v;
  }
}

double cosine(List<double> a, List<double> b) {
  if (a.length != b.length || a.isEmpty) return 0;
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (sqrt(na) * sqrt(nb));
}
