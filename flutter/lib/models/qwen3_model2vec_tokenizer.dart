import 'dart:convert';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'text_tokenizer.dart';

/// Tokenizer for futur/Qwen3-Embedding-0.6B-model2vec-onnx.
///
/// It mirrors that repository's NFC/punctuation/whitespace normalizer, byte-level
/// pre-tokenizer, and Unigram model. Keep this tied to the tokenizer hash in the
/// manifest; a tokenizer change requires new parity checks and reference vectors.
class Qwen3Model2VecTokenizer implements TextTokenizer {
  // The pinned ONNX embedding table has 151644 rows; later added-token ids are out of range.
  static const int _modelVocabularySize = 151644;

  Qwen3Model2VecTokenizer._(
      this._pieces, this._scores, this.special, this._unkId, this._maxLen);

  final Map<String, int> _pieces;
  final List<double> _scores;
  final int? _unkId;
  final int _maxLen;

  final Map<String, int> special;

  static const Set<int> _punctuation = {
    33,
    34,
    35,
    36,
    37,
    38,
    39,
    40,
    41,
    42,
    43,
    44,
    45,
    46,
    47,
    58,
    59,
    60,
    61,
    62,
    63,
    64,
    91,
    92,
    93,
    94,
    95,
    96,
    123,
    124,
    125,
    126,
  };

  static final List<int> _byteToRune = _makeByteToRune();

  factory Qwen3Model2VecTokenizer.fromJson(String json) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    final model = root['model'] as Map<String, dynamic>?;
    if (model == null || model['type'] != 'Unigram') {
      throw const FormatException('not a Unigram tokenizer.json');
    }

    final vocab = model['vocab'] as List;
    final pieces = <String, int>{};
    final scores = <double>[];
    var maxLen = 1;
    for (var i = 0; i < vocab.length; i++) {
      final row = vocab[i] as List;
      final piece = row[0] as String;
      pieces.putIfAbsent(piece, () => i);
      scores.add((row[1] as num).toDouble());
      if (piece.runes.length > maxLen) maxLen = piece.runes.length;
    }

    final special = <String, int>{};
    for (final token in root['added_tokens'] as List? ?? const []) {
      final row = token as Map<String, dynamic>;
      final id = (row['id'] as num).toInt();
      if (id < _modelVocabularySize) special[row['content'] as String] = id;
    }

    return Qwen3Model2VecTokenizer._(
      pieces,
      scores,
      special,
      (model['unk_id'] as num?)?.toInt(),
      maxLen,
    );
  }

  @override
  int? specialId(List<String> names) {
    for (final name in names) {
      final id = special[name];
      if (id != null) return id;
    }
    return null;
  }

  @override
  List<int> encode(String text) {
    if (text.isEmpty || special.isEmpty) return _encodeNormal(text);
    final tokens = special.keys.where((token) => token.isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final ids = <int>[];
    var segmentStart = 0;
    var at = 0;
    while (at < text.length) {
      String? matched;
      for (final token in tokens) {
        if (text.startsWith(token, at)) {
          matched = token;
          break;
        }
      }
      if (matched != null) {
        ids.addAll(_encodeNormal(text.substring(segmentStart, at)));
        ids.add(special[matched]!);
        at += matched.length;
        segmentStart = at;
      } else {
        at += text.codeUnitAt(at) >= 0xD800 && text.codeUnitAt(at) <= 0xDBFF
            ? 2
            : 1;
      }
    }
    ids.addAll(_encodeNormal(text.substring(segmentStart)));
    return ids;
  }

  List<int> _encodeNormal(String text) {
    final normalized = _normalize(text);
    if (normalized.isEmpty) return const [];
    return _encodeUnigram(_toByteLevel(' $normalized'));
  }

  static String _normalize(String text) {
    final nfc = unorm.nfc(text);
    final expanded = StringBuffer();
    for (final rune in nfc.runes) {
      expanded.writeCharCode(rune);
      if (_punctuation.contains(rune)) expanded.write(' ');
    }
    return expanded.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _toByteLevel(String text) =>
      String.fromCharCodes(utf8.encode(text).map((byte) => _byteToRune[byte]));

  List<int> _encodeUnigram(String text) {
    final runes = text.runes.toList();
    final best = List<double>.filled(runes.length + 1, double.negativeInfinity);
    final from = List<int>.filled(runes.length + 1, -1);
    final token = List<int>.filled(runes.length + 1, -1);
    best[0] = 0;

    for (var i = 0; i < runes.length; i++) {
      if (best[i] == double.negativeInfinity) continue;
      final endLimit = i + _maxLen < runes.length ? i + _maxLen : runes.length;
      var found = false;
      for (var end = i + 1; end <= endLimit; end++) {
        final piece = String.fromCharCodes(runes, i, end);
        final id = _pieces[piece];
        if (id == null) continue;
        found = true;
        final score = best[i] + _scores[id];
        if (score > best[end]) {
          best[end] = score;
          from[end] = i;
          token[end] = id;
        }
      }

      if (!found) {
        final unkId = _unkId;
        if (unkId != null) {
          final score = best[i] - 10;
          if (score > best[i + 1]) {
            best[i + 1] = score;
            from[i + 1] = i;
            token[i + 1] = unkId;
          }
        }
      }
    }

    final ids = <int>[];
    var at = runes.length;
    while (at > 0) {
      final previous = from[at];
      if (previous < 0) {
        throw const FormatException('tokenizer could not encode input');
      }
      ids.add(token[at]);
      at = previous;
    }
    return ids.reversed.toList();
  }

  static List<int> _makeByteToRune() {
    final visible = <int>[
      ...List<int>.generate(94, (i) => i + 33),
      ...List<int>.generate(12, (i) => i + 161),
      ...List<int>.generate(82, (i) => i + 174),
    ];
    final runes = List<int>.of(visible);
    var extra = 0;
    for (var byte = 0; byte < 256; byte++) {
      if (!visible.contains(byte)) {
        visible.add(byte);
        runes.add(256 + extra++);
      }
    }
    final mapping = List<int>.filled(256, 0);
    for (var i = 0; i < visible.length; i++) {
      mapping[visible[i]] = runes[i];
    }
    return mapping;
  }
}
