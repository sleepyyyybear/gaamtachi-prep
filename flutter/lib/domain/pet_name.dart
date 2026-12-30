import '../content/pet_name_blocklist.dart';

/// Why a pet name was refused. The screen maps each value to a short Vietnamese message.
enum PetNameProblem {
  missing,
  tooShort,
  tooLong,
  contactInfo,
  badCharacters,
  notAllowed,
  healthTerm,
}

class PetNameResult {
  const PetNameResult._(this.name, this.problem);

  /// The name with outer spaces removed and inner runs of spaces made one.
  final String name;
  final PetNameProblem? problem;
  bool get ok => problem == null;
}

/// Checks a pet name on the phone. Nothing is sent anywhere.
///
/// It is a heuristic, not a promise: it removes accents, turns digit look-alikes into letters
/// ("d1t" -> "dit"), joins letters spaced apart ("d m m" -> "dmm"), shortens stretched letters
/// ("fuuuck" -> "fuck") and then looks for listed words. Short words are matched only as whole
/// words and a few harmless words are set aside, so ordinary names ("Assam", "Cumin",
/// "Shih Tzu") pass. See content/pet_name_blocklist.dart for what is and is not listed.
class PetNameFilter {
  const PetNameFilter._();

  static const int minLength = 2;
  static const int maxLength = 16;

  static const String _from = 'àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ';
  static const String _to = 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';
  static const Map<String, String> _leet = {
    '0': 'o', '1': 'i', '3': 'e', '4': 'a', '5': 's', '7': 't', '@': 'a', '\$': 's', '!': 'i',
  };

  // Latin letters with Vietnamese marks, digits, space, hyphen, apostrophe. No emoji, no
  // symbols, no letters from other scripts that merely look like Latin ones.
  static final RegExp _allowed = RegExp(
    r"^[A-Za-z0-9\u00C0-\u00FF\u0102\u0103\u0110\u0111\u0128\u0129\u0168\u0169"
    r"\u01A0\u01A1\u01AF\u01B0\u1EA0-\u1EF9\u0300-\u0303\u0309\u0323 '\-]+$",
  );

  static final Set<String> _words = kBlockedWords.toSet();
  static final Set<String> _health = kHealthWords.toSet();

  /// Trim and collapse spaces. Use this for the stored name too.
  static String clean(String input) => input.trim().replaceAll(RegExp(r'\s+'), ' ');

  static PetNameResult check(String input) {
    final name = clean(input);
    if (name.isEmpty) return PetNameResult._(name, PetNameProblem.missing);
    final length = name.runes.length;
    if (length < minLength) return PetNameResult._(name, PetNameProblem.tooShort);
    if (length > maxLength) return PetNameResult._(name, PetNameProblem.tooLong);
    if (_looksLikeContact(name)) return PetNameResult._(name, PetNameProblem.contactInfo);
    if (!_allowed.hasMatch(name)) return PetNameResult._(name, PetNameProblem.badCharacters);
    final folded = fold(name);
    if (_isBlocked(folded)) return PetNameResult._(name, PetNameProblem.notAllowed);
    if (_isHealth(folded)) return PetNameResult._(name, PetNameProblem.healthTerm);
    return PetNameResult._(name, null);
  }

  /// Lowercase, no accents, digit look-alikes turned into letters. Visible for tests.
  static String fold(String input) {
    final out = StringBuffer();
    for (final r in input.toLowerCase().runes) {
      if (r >= 0x300 && r <= 0x36F) continue; // combining accent typed as a separate mark
      final ch = String.fromCharCode(r);
      final i = _from.indexOf(ch);
      out.write(i >= 0 ? _to[i] : (_leet[ch] ?? ch));
    }
    return out.toString();
  }

  static bool _looksLikeContact(String s) {
    final lower = s.toLowerCase();
    if (lower.contains('@') || lower.contains('://') || lower.contains('www')) return true;
    return RegExp(r'[0-9]').allMatches(s).length >= 5; // phone numbers, IDs
  }

  static String _collapse(String s) => s.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);

  static List<String> _tokens(String folded) {
    final raw = folded.split(RegExp(r'[^a-z]+')).where((t) => t.isNotEmpty);
    final out = <String>[];
    var run = StringBuffer();
    void flush() {
      if (run.isNotEmpty) out.add(run.toString());
      run = StringBuffer();
    }

    for (final t in raw) {
      if (t.length == 1) {
        run.write(t);
      } else {
        flush();
        out.add(t);
      }
    }
    flush();
    return out;
  }

  static bool _inWords(Set<String> set, List<String> tokens) {
    for (final t in tokens) {
      if (set.contains(t) || set.contains(_collapse(t))) return true;
    }
    return false;
  }

  static bool _isBlocked(String folded) {
    var letters = folded.replaceAll(RegExp(r'[^a-z]'), '');
    for (final ok in kInnocentContains) {
      letters = letters.replaceAll(ok, '0');
    }
    final squeezed = _collapse(letters);
    for (final bad in kBlockedContains) {
      if (letters.contains(bad)) return true;
      // "fuuuck": compare the squeezed text, but only with entries that have no double letter.
      if (_collapse(bad) == bad && squeezed.contains(bad)) return true;
    }
    return _inWords(_words, _tokens(folded));
  }

  static bool _isHealth(String folded) => _inWords(_health, _tokens(folded));
}
