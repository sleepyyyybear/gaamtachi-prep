import '../l10n/tr.dart';

/// Checks for the sign-up and set-up forms. Pure functions: each returns a
/// short message for the person, or null when the value is fine.
/// Messages are English keys, shown through `tr()` (Vietnamese in lib/l10n/vi.dart).
class SetupValidator {
  const SetupValidator._();

  static const int maxAlias = 40;
  static const int maxNickname = 30;
  static const int maxPills = 365;

  static String? alias(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return tr('Choose an alias. A nickname is fine.');
    if (t.length > maxAlias) return tr('Keep your alias under {n} characters.', {'n': maxAlias});
    if (RegExp(r'[\u0000-\u001f]').hasMatch(t)) return tr('Please use letters and numbers only.');
    return null;
  }

  /// The password opens the backup and cannot be reset, so it is typed twice.
  static String? password(String? pw, String? again, {required int min}) {
    if ((pw ?? '').length < min) return tr('Use at least {n} characters for your password.', {'n': min});
    if (pw != again) {
      return tr('The two passwords do not match. Please check them, because nobody can reset a forgotten password.');
    }
    return null;
  }

  static String? pills(String? v) {
    final n = int.tryParse((v ?? '').trim());
    if (n == null || n < 1) return tr('Enter how many pills are in the bottle.');
    if (n > maxPills) return tr('That is more than {n} pills. Please check the number.', {'n': maxPills});
    return null;
  }

  /// Pills picked up now, added to the [current] count.
  static String? morePills(String? v, int current) {
    final n = int.tryParse((v ?? '').trim());
    if (n == null || n < 1) return tr('Enter how many pills you picked up.');
    if (n > maxPills) return tr('That is more than {n} pills. Please check the number.', {'n': maxPills});
    if (current + n > maxPills) {
      return tr('That would make more than {n} pills in total. Please check the number.', {'n': maxPills});
    }
    return null;
  }

  /// "HH:mm", 24-hour, as the time picker stores it.
  static (int, int)? parseHm(String? v) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch((v ?? '').trim());
    if (m == null) return null;
    final h = int.parse(m[1]!);
    final min = int.parse(m[2]!);
    if (h > 23 || min > 59) return null;
    return (h, min);
  }

  static String? time(String? v) => parseHm(v) == null ? tr('Choose the time you take it.') : null;

  static String? nickname(String? v) {
    if ((v ?? '').trim().length > maxNickname) return tr('Keep the nickname under {n} characters.', {'n': maxNickname});
    return null;
  }

  /// Dates are "yyyy-mm-dd" as the date picker stores them.
  static DateTime? parseDate(String? v) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch((v ?? '').trim());
    if (m == null) return null;
    final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    return d.month == int.parse(m[2]!) ? d : null; // rejects 2026-02-31
  }

  static String? injectionDates(String? last, String? next, DateTime now) {
    final l = parseDate(last);
    final n = parseDate(next);
    if (l == null) return tr('Choose the date of your last injection.');
    if (n == null) return tr('Choose the date of your next visit.');
    final today = DateTime(now.year, now.month, now.day);
    if (l.isAfter(today)) return tr('The last injection date cannot be in the future.');
    if (!n.isAfter(l)) return tr('The next visit must come after the last injection.');
    if (n.isBefore(today)) return tr('Your next visit cannot be in the past.');
    if (n.isAfter(DateTime(today.year + 1, today.month, today.day))) {
      return tr('Your next visit is more than a year away. Please check the date.');
    }
    return null;
  }

  /// Editing an injection schedule: only the next visit can change.
  static String? nextVisit(String? next, DateTime now) {
    final n = parseDate(next);
    if (n == null) return tr('Choose the date of your next visit.');
    final today = DateTime(now.year, now.month, now.day);
    if (n.isBefore(today)) return tr('Your next visit cannot be in the past.');
    if (n.isAfter(DateTime(today.year + 1, today.month, today.day))) {
      return tr('Your next visit is more than a year away. Please check the date.');
    }
    return null;
  }

  /// The day of an HIV test being logged: today or earlier, within the last year.
  static String? testDate(String? v, DateTime now) {
    final d = parseDate(v);
    if (d == null) return tr('Choose the date of your test.');
    final today = DateTime(now.year, now.month, now.day);
    if (d.isAfter(today)) return tr('The test date cannot be in the future.');
    if (d.isBefore(DateTime(today.year - 1, today.month, today.day))) {
      return tr('That is more than a year ago. Please check the date.');
    }
    return null;
  }

  static String? confirmed(String? v) => v == '1' ? null : tr('Please tick the box to continue.');
}
