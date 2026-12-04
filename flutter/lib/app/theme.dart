import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

/// Design tokens taken from the interactive mockup.
class WColors {
  static const Color bg = Color(0xFFF3F6F1);
  static const Color green = Color(0xFF1F7A68);
  static const Color mint = Color(0xFFDDEFE9);
  static const Color deep = Color(0xFF14513F);
  static const Color warn = Color(0xFFFFF3DC);
  static const Color warnInk = Color(0xFF5A430C);
  static const Color info = Color(0xFFE3E8F6);
  static const Color line = Color(0xFFD5E0DA);
  static const Color ink = Color(0xFF1E2B28);
  static const Color quiet = Color(0xFF4A5A55);
  static const Color coin = Color(0xFFF4C95D);
  static const Color coinInk = Color(0xFF8A6212);
  static const Color pet = Color(0xFFF7B79B);
  static const Color petEar = Color(0xFFF2A07F);
  static const Color petBelly = Color(0xFFFCDCCB);
  static const Color petCheek = Color(0xFFF08E8E);
  static const Color petInk = Color(0xFF3A2A25);
  static const Color dark = Color(0xFF12201C);
  static const Color darkCard = Color(0xFF1D3029);
  static const Color darkInk = Color(0xFFF3F6F1);
  static const Color darkQuiet = Color(0xFFBCD0C8);
  static const Color darkAccent = Color(0xFF7FE3C6);
  static const Color darkLine = Color(0xFF5E766C);
  static const Color darkGood = Color(0xFF214A3C);
  static const Color darkWarn = Color(0xFF493B1F);
  static const Color darkWarnInk = Color(0xFFFFDEA1);
  static const Color darkInfo = Color(0xFF283449);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;
  static Color inkFor(BuildContext context) =>
      isDark(context) ? darkInk : ink;
  static Color quietFor(BuildContext context) =>
      isDark(context) ? darkQuiet : quiet;
  static Color cardFor(BuildContext context) =>
      isDark(context) ? darkCard : Colors.white;
  static Color accentFor(BuildContext context) =>
      isDark(context) ? darkAccent : green;
  static Color selectedInkFor(BuildContext context) =>
      isDark(context) ? darkAccent : deep;
  static Color lineFor(BuildContext context) =>
      isDark(context) ? darkLine : line;
  static Color goodSurfaceFor(BuildContext context) =>
      isDark(context) ? darkGood : mint;
  static Color warnSurfaceFor(BuildContext context) =>
      isDark(context) ? darkWarn : warn;
  static Color warnInkFor(BuildContext context) =>
      isDark(context) ? darkWarnInk : warnInk;
  static Color infoSurfaceFor(BuildContext context) =>
      isDark(context) ? darkInfo : info;
}

class WSpace {
  static const double page = 20; // side gutter
  static const double gap = 12; // between blocks
  static const double target = 52; // minimum comfortable touch height (44 is the floor)
}

class WRadius {
  static const double chip = 999;
  static const double card = 22;
  static const double row = 16;
  static const double button = 16;
}

class WText {
  static const double h = 22;
  static const double body = 16;
  static const double small = 14;
}

/// One place for the app theme. Nunito via google_fonts (downloads on first
/// run). To work offline, bundle the font files and replace GoogleFonts with
/// fontFamily: 'Nunito' plus a fonts: entry in pubspec.yaml.
ThemeData buildTheme({required bool dark}) {
  final base = ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    colorSchemeSeed: WColors.green,
    scaffoldBackgroundColor: dark ? WColors.dark : WColors.bg,
  );
  final nunito = GoogleFonts.nunito();
  final text = base.textTheme.apply(fontFamily: nunito.fontFamily);
  return base.copyWith(
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: dark ? WColors.dark : WColors.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: GoogleFonts.nunito(
        fontSize: 18,
        fontWeight: FontWeight.w800,
        color: dark ? WColors.darkInk : WColors.ink,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(WSpace.target),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(WRadius.button)),
        backgroundColor: dark ? WColors.darkAccent : WColors.green,
        foregroundColor: dark ? WColors.dark : Colors.white,
        textStyle: GoogleFonts.nunito(fontSize: 16, fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(WSpace.target),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(WRadius.button)),
        side: BorderSide(color: dark ? WColors.darkLine : const Color(0xFFC9D6D0), width: 2),
        foregroundColor: dark ? WColors.darkInk : WColors.ink,
        textStyle: GoogleFonts.nunito(fontSize: 16, fontWeight: FontWeight.w800),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: dark ? WColors.darkCard : Colors.white,
      indicatorColor: dark ? WColors.darkAccent : WColors.mint,
      labelTextStyle: WidgetStatePropertyAll(
        GoogleFonts.nunito(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
  );
}
