/// Removes what could identify someone from a question before it leaves the phone.
///
/// What it can do: phone numbers and other long digit runs, email addresses, links,
/// @handles, full dates, and any name the app itself knows (the person's alias, the pill
/// nickname, clinic names). What it cannot do: spot a name or a place the app has never
/// seen (no model looks for names or places). The consent screen says so and asks people not to type them.
class AdvisorRedaction {
  const AdvisorRedaction(this.text, this.changes);
  final String text;

  /// How many things were replaced (never what they were).
  final int changes;
}

class AdvisorRedactor {
  const AdvisorRedactor({this.maxLength = 500});
  final int maxLength;

  static final RegExp _email = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+');
  static final RegExp _url = RegExp(r'(?:https?://|www\.)\S+|\b[\w-]+(?:\.[\w-]+)*\.(?:com|net|org|vn|io|co|info|me|app)\b\S*',
      caseSensitive: false);
  static final RegExp _handle = RegExp(r'(?<![\w])@\w{2,}');
  static final RegExp _date = RegExp(r'\b\d{1,2}[/.-]\d{1,2}[/.-]\d{2,4}\b');
  // A run of digits that may be split by spaces, dots, dashes or brackets: 6 digits or more.
  static final RegExp _digits = RegExp(r'\+?\d(?:[\d\s().-]*\d)?');

  AdvisorRedaction redact(String input, {Iterable<String> known = const []}) {
    var s = input.trim();
    var n = 0;
    String swap(String text, RegExp re, String token) =>
        text.replaceAllMapped(re, (_) {
          n++;
          return token;
        });

    s = swap(s, _email, '[email]');
    s = swap(s, _url, '[link]');
    s = swap(s, _handle, '[handle]');
    s = swap(s, _date, '[date]');
    s = s.replaceAllMapped(_digits, (m) {
      final digits = m[0]!.replaceAll(RegExp(r'\D'), '');
      if (digits.length < 6) return m[0]!; // "72 hours", "2-1-1" and the like stay
      n++;
      return '[number]';
    });
    for (final raw in known) {
      final name = raw.trim();
      if (name.length < 3) continue; // shorter ones would cut ordinary words
      // Whole words only, so a name never cuts into a longer word.
      final re = RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{N}])',
          caseSensitive: false, unicode: true);
      s = swap(s, re, '[name]');
    }
    if (s.length > maxLength) {
      s = s.substring(0, maxLength).trimRight();
      n++;
    }
    return AdvisorRedaction(s, n);
  }
}
