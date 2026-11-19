import 'safety_router.dart';
import 'safety_rules.dart';
import 'text_normalizer.dart';

/// Rule-based router. Offline, no model, same answer every time.
///
/// Reads every candidate (voice gives several), applies every rule, and returns
/// the most serious hit: help card beats sympathy, and among help cards
/// crisis > coercion > allergic > symptoms > exposure.
class RuleSafetyRouter implements SafetyRouter {
  const RuleSafetyRouter({this.rules = kSafetyRules});
  final List<SafetyRule> rules;

  static const List<String> _priority = [
    'crisis', 'coercion', 'allergic', 'symptoms', 'exposure', 'low_mood',
  ];

  @override
  SafetyResult check(List<String> candidates) {
    SafetyResult best = SafetyResult.none;
    for (final text in candidates) {
      final tokens = tokenize(text);
      if (tokens.isEmpty) continue;
      for (final r in rules) {
        if (!_fires(r, tokens)) continue;
        final hit = SafetyResult(r.level, category: r.category, ruleId: r.id);
        if (_rank(hit) < _rank(best)) best = hit;
      }
    }
    return best;
  }

  static int _rank(SafetyResult r) {
    if (r.level == SafetyLevel.none) return 1000;
    final base = r.level == SafetyLevel.helpCard ? 0 : 100;
    final i = _priority.indexOf(r.category ?? '');
    return base + (i < 0 ? 50 : i);
  }

  // ---- matching --------------------------------------------------------------

  static bool _fires(SafetyRule r, List<String> t) {
    final first = r.groups.first;
    for (var i = 0; i < t.length; i++) {
      if (!_hit(t[i], first)) continue;
      final pos = <int>[i];
      var ok = true;
      for (var g = 1; g < r.groups.length; g++) {
        final found = r.ordered ? _orderedFind(t, pos.last, r, g) : _nearest(t, i, pos, r, g);
        if (found == null) {
          ok = false;
          break;
        }
        pos.add(found);
      }
      if (!ok) continue;
      if (_vetoed(t, pos, r)) continue;
      if (r.negatable && _negated(t, pos[r.eventGroup ?? (r.groups.length - 1)])) continue;
      return true;
    }
    return false;
  }

  static int? _orderedFind(List<String> t, int from, SafetyRule r, int g) {
    for (var j = from + 1; j <= from + r.window && j < t.length; j++) {
      if (_hit(t[j], r.groups[g])) return j;
    }
    return null;
  }

  static int? _nearest(List<String> t, int anchor, List<int> used, SafetyRule r, int g) {
    for (var d = 1; d <= r.window; d++) {
      for (final j in [anchor - d, anchor + d]) {
        if (j < 0 || j >= t.length || used.contains(j)) continue;
        if (_hit(t[j], r.groups[g])) return j;
      }
    }
    return null;
  }

  static bool _vetoed(List<String> t, List<int> pos, SafetyRule r) {
    if (r.id == 'crisis.suicide' &&
        t.any((token) => const {'phim', 'movie', 'film', 'article', 'articles'}.contains(token))) {
      return true;
    }
    if (r.veto.isEmpty) return false;
    final lo = (pos.reduce((a, b) => a < b ? a : b) - 2).clamp(0, t.length).toInt();
    final hi = pos.reduce((a, b) => a > b ? a : b);
    for (var k = lo; k <= hi + 2 && k < t.length; k++) {
      if (pos.contains(k)) continue;
      if (r.veto.contains(t[k])) return true;
    }
    return false;
  }

  /// "no swelling", "didn't break", "khong bi rach": a denial directly in front.
  static bool _negated(List<String> t, int p) {
    if (p >= 1 && kNegators.contains(t[p - 1])) return true;
    if (p >= 2 && kNegationFillers.contains(t[p - 1]) && kNegators.contains(t[p - 2])) return true;
    return false;
  }

  static bool _hit(String token, List<String> words) {
    for (final w in words) {
      if (token == w) return true;
      // Typos, for longer words only. Short words are too easy to confuse
      // (raped / raced, swell / smell).
      if (token.length >= 7 && w.length >= 7 && _withinOneEdit(token, w)) return true;
    }
    return false;
  }

  static bool _withinOneEdit(String a, String b) {
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0, j = 0, edits = 0;
    while (i < a.length && j < b.length) {
      if (a[i] == b[j]) {
        i++;
        j++;
        continue;
      }
      if (++edits > 1) return false;
      if (a.length > b.length) {
        i++;
      } else if (b.length > a.length) {
        j++;
      } else {
        i++;
        j++;
      }
    }
    return edits + (a.length - i) + (b.length - j) <= 1;
  }
}
