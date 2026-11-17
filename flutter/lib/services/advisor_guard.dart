/// Checks an answer from the server before it is shown. The server is ours, but an
/// answer comes from a language model, so the phone does not trust it blindly.
///
/// An answer is shown only when it is not empty, not too long, names at least one
/// source, and contains no link and no phone number. (Clinic numbers always come from
/// the signed clinic list, never from a model.)
class AdvisorCitation {
  const AdvisorCitation(this.title, this.version);
  final String title;
  final String version;

  @override
  String toString() => version.isEmpty ? title : '$title · $version';
}

class AdvisorGuard {
  const AdvisorGuard({this.maxAnswer = 1200, this.maxCitations = 5});
  final int maxAnswer;
  final int maxCitations;

  static final RegExp _link = RegExp(r'https?://|www\.|\]\(|\b[\w-]+\.(?:com|net|org|vn|io|info|me)\b', caseSensitive: false);
  static final RegExp _longDigits = RegExp(r'\d(?:[\s().-]*\d){5,}');

  /// Returns null when fine, else a short reason (for logs and tests, never shown).
  String? problem(String answer, List<AdvisorCitation> citations) {
    final a = answer.trim();
    if (a.isEmpty) return 'empty';
    if (a.length > maxAnswer) return 'too long';
    if (citations.isEmpty) return 'no source';
    if (citations.length > maxCitations) return 'too many sources';
    for (final c in citations) {
      if (c.title.trim().isEmpty || c.title.length > 120 || c.version.length > 40) return 'bad source';
    }
    if (_link.hasMatch(a)) return 'link';
    if (_longDigits.hasMatch(a)) return 'number';
    return null;
  }
}
