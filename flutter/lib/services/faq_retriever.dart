import 'dart:math';

import '../content/faq_entry.dart';
import 'text_normalizer.dart';

/// A question reduced to the words that carry meaning.
const Set<String> _stop = {
  // English
  'a', 'an', 'the', 'is', 'are', 'am', 'was', 'were', 'be', 'been', 'i', 'me', 'my', 'we', 'you', 'your',
  'do', 'does', 'did', 'if', 'to', 'of', 'in', 'on', 'at', 'it', 'its', 'can', 'could', 'should', 'will',
  'would', 'what', 'how', 'why', 'when', 'which', 'for', 'and', 'or', 'with', 'so', 'that', 'this', 'there',
  'have', 'has', 'had', 'about', 'ok', 'im', 'ive', 'any', 'some', 'get', 'got', 'then', 'now', 'than',
  // Too generic to carry a question on their own.
  'time', 'day', 'today', 'tomorrow', 'yesterday', 'tonight', 'thing', 'way', 'lot', 'good', 'bad', 'new', 'old',
  'need', 'want', 'know', 'tell', 'say', 'please', 'thank', 'thanks', 'help',
  // Vietnamese (accents stripped)
  'toi', 'minh', 'em', 'anh', 'chi', 'la', 'co', 'thi', 'va', 'cua', 'cho', 'nhu', 'the', 'nao', 'gi', 'bi',
  'duoc', 'nen', 'nhe', 'vay', 'nay', 'do', 'trong', 'khi', 'neu', 'roi', 'rat', 'cung', 'se', 'dang', 'o',
  'ma', 'a', 'oi', 'khong', 'ko', 'sao', 'ngay', 'hom',
};

const Map<String, String> _irregular = {
  'took': 'take', 'taken': 'take', 'takes': 'take', 'taking': 'take',
  'forgot': 'forget', 'forgotten': 'forget', 'forgetting': 'forget',
  'threw': 'throw', 'thrown': 'throw', 'throwing': 'throw',
  'drank': 'drink', 'drunk': 'drink', 'drinking': 'drink',
  'vomited': 'vomit', 'vomiting': 'vomit',
  'missed': 'miss', 'missing': 'miss',
  'stopped': 'stop', 'stopping': 'stop',
  'delayed': 'delay', 'late': 'late', 'later': 'late',
  'ate': 'eat', 'eaten': 'eat',
};

String _stem(String t) {
  final irr = _irregular[t];
  if (irr != null) return irr;
  if (t.length > 5 && t.endsWith('ing')) return t.substring(0, t.length - 3);
  if (t.length > 4 && t.endsWith('ed')) return t.substring(0, t.length - 2);
  if (t.length > 4 && t.endsWith('ies')) return '${t.substring(0, t.length - 3)}y';
  if (t.length > 3 && t.endsWith('s') && !t.endsWith('ss')) return t.substring(0, t.length - 1);
  return t;
}

/// Content words of [text], lowercased, accents stripped, stemmed, no filler.
List<String> contentTokens(String text) =>
    [for (final t in tokenize(text)) if (!_stop.contains(t)) _stem(t)];

/// True when the text looks Vietnamese: it has Vietnamese letters, or several
/// very common Vietnamese words.
bool looksVietnamese(String text) {
  if (RegExp(r'[àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ]',
          caseSensitive: false)
      .hasMatch(text)) {
    return true;
  }
  const common = {'toi', 'khong', 'thuoc', 'uong', 'bao', 'lau', 'nao', 'gi', 'duoc', 'co', 'minh', 'em', 'bi', 'va'};
  final t = tokenize(text);
  return t.where(common.contains).length >= 2;
}

class FaqMatch {
  const FaqMatch(this.entry, this.coverage, this.score);
  final FaqEntry entry;

  /// Share of the question's meaning (idf-weighted) found in this entry, 0 to 1.
  final double coverage;

  /// BM25 score, used only to order close candidates.
  final double score;
}

/// Lexical retrieval over the shipped FAQ: BM25 plus an idf-weighted coverage
/// number. Offline, same answer every time, no model.
///
/// Later a BGE-M3 similarity can sit behind this same interface for questions
/// that share no words with the FAQ. Until then, anything not found is "I don't
/// know that one yet", never a guess.
class FaqRetriever {
  FaqRetriever(Iterable<FaqEntry> entries) : _docs = [] {
    final df = <String, int>{};
    var total = 0;
    for (final e in entries) {
      final tokens = contentTokens(
          [...e.questionsEn, ...e.questionsVi, ...e.keywords].join(' '));
      final tf = <String, int>{};
      for (final t in tokens) {
        tf[t] = (tf[t] ?? 0) + 1;
      }
      for (final t in tf.keys) {
        df[t] = (df[t] ?? 0) + 1;
      }
      total += tokens.length;
      _docs.add(_Doc(e, tf, tokens.length));
    }
    _n = _docs.length;
    _avg = _n == 0 ? 1 : total / _n;
    _df = df;
  }

  final List<_Doc> _docs;
  late final int _n;
  late final double _avg;
  late final Map<String, int> _df;

  double _idf(String t) {
    final d = _df[t] ?? 0;
    return log(1 + (_n - d + 0.5) / (d + 0.5));
  }

  /// How many entries contain [token] (a stemmed content word). 0 if unknown.
  int docFreq(String token) => _df[token] ?? 0;

  /// Best matches first. Empty when no content word is known.
  List<FaqMatch> search(String question, {int limit = 3}) {
    final q = contentTokens(question);
    if (q.isEmpty || _n == 0) return const [];
    final unique = q.toSet();
    // Words the FAQ has never seen carry weight too, so a question made of
    // unknown words cannot score high on one lucky word.
    final unknownWeight = log(1 + (_n + 0.5) / 0.5);
    double all = 0;
    for (final t in unique) {
      all += (_df.containsKey(t)) ? _idf(t) : unknownWeight;
    }
    final out = <FaqMatch>[];
    for (final d in _docs) {
      double hit = 0;
      double bm = 0;
      for (final t in unique) {
        final f = d.tf[t];
        if (f == null) continue;
        hit += _idf(t);
        bm += _idf(t) * (f * 2.2) / (f + 1.2 * (1 - 0.75 + 0.75 * d.len / _avg));
      }
      if (hit > 0) out.add(FaqMatch(d.entry, all == 0 ? 0 : hit / all, bm));
    }
    out.sort((a, b) {
      final c = b.coverage.compareTo(a.coverage);
      return c != 0 ? c : b.score.compareTo(a.score);
    });
    return out.length > limit ? out.sublist(0, limit) : out;
  }
}

class _Doc {
  _Doc(this.entry, this.tf, this.len);
  final FaqEntry entry;
  final Map<String, int> tf;
  final int len;
}
