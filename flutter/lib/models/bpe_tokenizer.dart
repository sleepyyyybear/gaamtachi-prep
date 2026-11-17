import 'dart:convert';

import 'text_tokenizer.dart';

/// The BPE tokenizer with byte fallback that Laya multilingual (mmBERT, Gemma-style) uses,
/// read from its `tokenizer.json`.
///
/// Follows the published description of that tokenizer: spaces become "▁", a "▁" is put at
/// the start, the text is cut so that every "▁" starts a new piece, each piece is merged by the
/// merge table (lowest rank first), and a character the vocabulary does not have becomes its
/// UTF-8 bytes as `<0xHH>` tokens. NOT done: any other normalisation (the contract says there
/// is none). Compare with the Python tokenizer before relying on it (`tool/eval_safety_net.py
/// --check-tokens`).
class BpeTokenizer implements TextTokenizer {
  BpeTokenizer._(this._vocab, this._ranks, this._special, this.unkId, this._byteFallback, this._ignoreMerges);

  final Map<String, int> _vocab;
  final Map<String, int> _ranks; // "left right" -> rank
  final Map<String, int> _special;
  final int unkId;
  final bool _byteFallback;
  final bool _ignoreMerges;

  static const String mark = '▁'; // ▁

  /// Throws [FormatException] for a file that is not a BPE tokenizer.json.
  factory BpeTokenizer.fromJson(String json) {
    final m = jsonDecode(json) as Map<String, dynamic>;
    final model = m['model'] as Map<String, dynamic>?;
    if (model == null || model['type'] != 'BPE') throw const FormatException('not a BPE tokenizer.json');
    final vocab = <String, int>{
      for (final e in (model['vocab'] as Map<String, dynamic>).entries) e.key: (e.value as num).toInt()
    };
    final ranks = <String, int>{};
    final merges = model['merges'] as List? ?? const [];
    for (var i = 0; i < merges.length; i++) {
      final row = merges[i];
      final key = row is String ? row : '${(row as List)[0]} ${row[1]}';
      ranks.putIfAbsent(key, () => i);
    }
    final special = <String, int>{};
    for (final t in (m['added_tokens'] as List? ?? const [])) {
      final row = t as Map<String, dynamic>;
      special[row['content'] as String] = (row['id'] as num).toInt();
      vocab.putIfAbsent(row['content'] as String, () => (row['id'] as num).toInt());
    }
    final unkName = model['unk_token'] as String?;
    final unk = (unkName != null ? vocab[unkName] : null) ?? special['<unk>'] ?? 3;
    return BpeTokenizer._(vocab, ranks, special, unk, model['byte_fallback'] == true, model['ignore_merges'] == true);
  }

  @override
  int? specialId(List<String> names) {
    for (final n in names) {
      final id = _special[n];
      if (id != null) return id;
    }
    return null;
  }

  /// The pieces the text is cut into before merging: every "▁" starts a new piece.
  static List<String> pieces(String text) {
    var s = text.replaceAll(' ', mark);
    if (s.isEmpty) return const [];
    if (!s.startsWith(mark)) s = mark + s;
    final out = <String>[];
    final cur = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      if (ch == mark && cur.isNotEmpty) {
        out.add(cur.toString());
        cur.clear();
      }
      cur.write(ch);
    }
    if (cur.isNotEmpty) out.add(cur.toString());
    return out;
  }

  List<int> _bpe(String piece) {
    if (_ignoreMerges) {
      final whole = _vocab[piece];
      if (whole != null) return [whole];
    }
    var symbols = <String>[];
    for (final r in piece.runes) {
      final ch = String.fromCharCode(r);
      if (_vocab.containsKey(ch)) {
        symbols.add(ch);
      } else if (_byteFallback) {
        for (final b in utf8.encode(ch)) {
          symbols.add('<0x${b.toRadixString(16).toUpperCase().padLeft(2, '0')}>');
        }
      } else {
        symbols.add(ch); // becomes the unknown token below
      }
    }
    while (symbols.length > 1) {
      var bestRank = -1;
      var bestAt = -1;
      for (var i = 0; i < symbols.length - 1; i++) {
        final r = _ranks['${symbols[i]} ${symbols[i + 1]}'];
        if (r != null && (bestRank < 0 || r < bestRank)) {
          bestRank = r;
          bestAt = i;
        }
      }
      if (bestAt < 0) break;
      symbols = [...symbols.sublist(0, bestAt), symbols[bestAt] + symbols[bestAt + 1], ...symbols.sublist(bestAt + 2)];
    }
    return [for (final s in symbols) _vocab[s] ?? unkId];
  }

  @override
  List<int> encode(String text) {
    final out = <int>[];
    for (final p in pieces(text)) {
      out.addAll(_bpe(p));
    }
    return out;
  }
}
