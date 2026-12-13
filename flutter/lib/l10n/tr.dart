import 'vi.dart';

enum AppLang { en, vi }

/// The words shown in the app. Every visible English string in the code is a key;
/// Vietnamese comes from [kVi]. A key with no translation shows in English, so a
/// missing line can never blank a screen. `tool/check_l10n.py` lists what is missing.
///
/// Keys with a value inside use `{name}`: `tr('{n} pills left', {'n': 5})`.
/// Clinical and safety wording in [kVi] is a DRAFT until a Vietnamese-speaking
/// clinician and counsellor have reviewed it.
class L10n {
  L10n._();

  static AppLang lang = AppLang.vi;

  /// The pet's name in the source text. Whatever the person chose replaces it on screen,
  /// in both languages, so no string has to be written twice.
  static const String defaultPetName = 'Gaâmtachi';
  static String petName = defaultPetName;

  /// Replaceable in tests.
  static Map<String, String> table = kVi;

  static bool get isVi => lang == AppLang.vi;
}

String tr(String key, [Map<String, Object?>? args]) {
  return translateFor(L10n.lang, key, args);
}

String translateFor(
  AppLang lang,
  String key, [
  Map<String, Object?>? args,
]) {
  var out = key;
  if (lang == AppLang.vi) out = L10n.table[key] ?? key;
  if (L10n.petName != L10n.defaultPetName) out = out.replaceAll(L10n.defaultPetName, L10n.petName);
  if (args != null) {
    args.forEach((k, v) => out = out.replaceAll('{$k}', '$v'));
  }
  return out;
}
