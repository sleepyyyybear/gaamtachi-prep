/// Checks that a reworded answer did not change the facts. Today the app shows
/// authored text as written, so this is a guard for the day a small model is
/// allowed to rephrase it in the pet's voice: numbers must match exactly and
/// the amount of negation must not change.
class AnswerVerifier {
  const AnswerVerifier();

  static final RegExp _digits = RegExp(r'\d+');
  static final RegExp _neg = RegExp(
      r"\b(not|no|never|cannot|cant|can't|don't|dont|without|nobody|nothing|khong|không|chưa|chua)\b",
      caseSensitive: false);

  bool preservesFacts(String source, String output) {
    final a = _digits.allMatches(source).map((m) => m[0]!).toList()..sort();
    final b = _digits.allMatches(output).map((m) => m[0]!).toList()..sort();
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return _neg.allMatches(source).length == _neg.allMatches(output).length;
  }
}
