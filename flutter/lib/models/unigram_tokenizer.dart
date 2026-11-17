import 'dart:convert';

import 'text_tokenizer.dart';

/// A SentencePiece "Unigram" tokenizer read from a Hugging Face `tokenizer.json`
/// (BGE-M3 uses the XLM-R one).
///
/// What it does: splits the text into words, puts the word-start mark "▁" in front of each,
/// then finds the highest-scoring cut into pieces from the vocabulary (Viterbi). What it
/// does NOT do: the model's own text normalisation table (the "precompiled charsmap": full
/// Unicode NFKC and a few special rules). Vietnamese typed with ordinary precomposed letters
/// is unaffected; unusual characters may be cut into different pieces than the Python
/// tokenizer would, which can shift an embedding slightly. Compare against the Python
/// tokenizer on a sample of real messages before relying on it (see `tool/export_models.py`).
class UnigramTokenizer implements TextTokenizer {
  UnigramTokenizer._(this._pieces, this._ids, this._scores, this.unkId, this.special, this._maxLen, this._minScore);

  final Map<String, int> _pieces; // piece -> position in the vocabulary
  final List<int> _ids; // position -> token id (the position itself unless remapped)
  final List<double> _scores;
  final int unkId;

  /// Special and added tokens by their text ("<s>", "[CLS]", "<<ENT>>", ...).
  final Map<String, int> special;
  final int _maxLen;
  final double _minScore;

  static const String mark = '▁'; // ▁

  /// Throws [FormatException] for a file that is not a Unigram tokenizer.
  factory UnigramTokenizer.fromJson(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final model = m['model'] as Map<String, dynamic>?;
    if (model == null || model['type'] != 'Unigram') {
      throw const FormatException('not a Unigram tokenizer.json');
    }
    final vocab = model['vocab'] as List;
    final pieces = <String, int>{};
    final scores = <double>[];
    var maxLen = 1;
    var minScore = 0.0;
    for (var i = 0; i < vocab.length; i++) {
      final row = vocab[i] as List;
      final p = row[0] as String;
      final s = (row[1] as num).toDouble();
      pieces.putIfAbsent(p, () => i);
      scores.add(s);
      if (p.runes.length > maxLen) maxLen = p.runes.length;
      if (s < minScore) minScore = s;
    }
    final special = <String, int>{};
    for (final t in (m['added_tokens'] as List? ?? const [])) {
      final row = t as Map<String, dynamic>;
      special[row['content'] as String] = (row['id'] as num).toInt();
    }
    final unk = (model['unk_id'] as num?)?.toInt() ?? 0;
    return UnigramTokenizer._(pieces, List<int>.generate(vocab.length, (i) => i), scores, unk, special, maxLen, minScore);
  }

  @override
  int? specialId(List<String> names) {
    for (final n in names) {
      final id = special[n];
      if (id != null) return id;
    }
    return null;
  }

  /// Token ids for one word, with the word-start mark. No special tokens added.
  List<int> encodeWord(String word) {
    final w = word.trim().replaceAll(RegExp(r'\s+'), mark);
    if (w.isEmpty) return const [];
    final text = (mark + w).runes.toList();
    final n = text.length;
    final best = List<double>.filled(n + 1, double.negativeInfinity);
    final from = List<int>.filled(n + 1, -1);
    final pid = List<int>.filled(n + 1, -1);
    best[0] = 0;
    final unkScore = _minScore - 10;
    for (var i = 0; i < n; i++) {
      if (best[i] == double.negativeInfinity) continue;
      var found = false;
      final top = i + _maxLen < n ? i + _maxLen : n;
      for (var j = i + 1; j <= top; j++) {
        final piece = String.fromCharCodes(text.sublist(i, j));
        final idx = _pieces[piece];
        if (idx == null) continue;
        found = true;
        final sc = best[i] + _scores[idx];
        if (sc > best[j]) {
          best[j] = sc;
          from[j] = i;
          pid[j] = _ids[idx];
        }
      }
      if (!found) {
        // A character the vocabulary does not know: one unknown token for it.
        final sc = best[i] + unkScore;
        if (sc > best[i + 1]) {
          best[i + 1] = sc;
          from[i + 1] = i;
          pid[i + 1] = unkId;
        }
      }
    }
    final out = <int>[];
    var at = n;
    while (at > 0) {
      out.add(pid[at]);
      at = from[at];
    }
    return out.reversed.toList();
  }

  /// Token ids for a sentence: words split on spaces, each encoded on its own.
  @override
  List<int> encode(String text) {
    final out = <int>[];
    for (final w in text.trim().split(RegExp(r'\s+'))) {
      out.addAll(encodeWord(w));
    }
    return out;
  }
}
