import '../content/pet_name_blocklist.dart';
import '../domain/pet_name.dart';

/// Checks an answer from the server or local model before it is shown.
/// The model runs on-device or on our server, but an answer comes from a language model,
/// so the phone does not trust it blindly.
///
/// An answer is shown only when it is not empty, not too long, names at least one
/// source (for clinical queries), and contains no link, no phone number, and no profanity.
class AdvisorCitation {
  const AdvisorCitation(this.title, this.version);
  final String title;
  final String version;

  @override
  String toString() => version.isEmpty ? title : '$title · $version';
}

class AdvisorGuard {
  const AdvisorGuard({
    this.maxAnswer = 1200,
    this.maxCitations = 5,
    this.requireCitations = true,
  });

  final int maxAnswer;
  final int maxCitations;
  final bool requireCitations;

  static final RegExp _link = RegExp(
    r'https?://|www\.|\]\(|\b[\w-]+\.(?:com|net|org|vn|io|info|me)\b',
    caseSensitive: false,
  );
  static final RegExp _longDigits = RegExp(r'\d(?:[\s().-]*\d){5,}');

  /// Returns null when fine, else a short reason (for logs and tests, never shown).
  String? problem(String answer, List<AdvisorCitation> citations) {
    final a = answer.trim();
    if (a.isEmpty) return 'empty';
    if (a.length > maxAnswer) return 'too long';
    if (requireCitations) {
      if (citations.isEmpty) return 'no source';
      if (citations.length > maxCitations) return 'too many sources';
      for (final c in citations) {
        if (c.title.trim().isEmpty || c.title.length > 120 || c.version.length > 80) {
          return 'bad source';
        }
      }
    }
    if (_link.hasMatch(a)) return 'link';
    if (_longDigits.hasMatch(a)) return 'number';
    if (hasToxicity(a)) return 'profanity';
    return null;
  }

  /// Checks if [text] contains profanity, slurs, or toxic patterns.
  static bool hasToxicity(String text) {
    final folded = PetNameFilter.fold(text);
    final collapsed = folded.replaceAll(RegExp(r'\s+'), '');
    for (final b in kBlockedContains) {
      if (collapsed.contains(b)) return true;
    }
    final words = folded.split(RegExp(r'[^a-z0-9]+')).toSet();
    final rawLower = text.toLowerCase();
    for (final w in kBlockedWords) {
      if (words.contains(w)) {
        // 'ngu' in folded text could be 'ngủ' (sleep/bedtime).
        // Only block if the original text does not use the legitimate medical word 'ngủ'.
        if (w == 'ngu' && rawLower.contains('ngủ')) {
          continue;
        }
        return true;
      }
    }
    return false;
  }
}
