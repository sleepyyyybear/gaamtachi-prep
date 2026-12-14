import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:home_widget/home_widget.dart';

/// Keys stored in SharedPreferences / UserDefaults for the home-screen widget.
class _Keys {
  static const schemaVersion = 'widget_schema_version';
  static const locale = 'widget_locale';
  static const species = 'widget_species';
  static const mood = 'widget_mood';
  static const phraseId = 'widget_phrase_id';
}

/// App Group identifier for iOS WidgetKit shared container.
const String kAppGroupId = 'group.com.gaamtachi.gaamtachi';

/// Neutral phrases that never depend on health state.
/// Index 0, 1, 2 map to the native string arrays on Android and iOS.
class _Phrases {
  static const en = [
    'Your pet says hi',
    'Feed your pet',
    'Check in with your pet',
  ];
  static const vi = [
    'Thú cưng chào bạn',
    'Cho thú cưng ăn nhé',
    'Nhớ thăm thú cưng',
  ];
}

/// Service that writes the display record for the home-screen widget.
///
/// The widget receives only: schema version, locale, species, mood, phrase ID.
/// No health data, no SQLCipher key, no dose data.
class HomeWidgetService {
  static final _random = Random();
  static bool _initialized = false;

  /// Initialise the widget. Call once during app bootstrap.
  /// Sets the App Group ID for iOS so the widget extension can read the data.
  static Future<void> initialize() async {
    if (_initialized || kIsWeb || !Platform.isIOS) return;
    await HomeWidget.setAppGroupId(kAppGroupId);
    _initialized = true;
  }

  /// Write the display record so the native widget can read it.
  ///
  /// [species] is 'dog' or 'cat'.
  /// [locale] is 'en' or 'vi'.
  /// [mood] is 'happy' or 'waiting'.
  static Future<void> updateWidget({
    required String species,
    required String locale,
    required String mood,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;

    final phraseId = _random.nextInt(3);
    await HomeWidget.saveWidgetData(_Keys.schemaVersion, 1);
    await HomeWidget.saveWidgetData(_Keys.locale, locale);
    await HomeWidget.saveWidgetData(_Keys.species, species);
    await HomeWidget.saveWidgetData(_Keys.mood, mood);
    await HomeWidget.saveWidgetData(_Keys.phraseId, phraseId);

    // Trigger a refresh on both platforms
    await HomeWidget.updateWidget(
      name: 'GaamtachiWidget',
      androidName: 'GaamtachiWidget',
    );
  }

  /// Remove the display record. The widget will fall back to the generic dog.
  static Future<void> disableWidget() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    await HomeWidget.saveWidgetData(_Keys.schemaVersion, 0);
    await HomeWidget.updateWidget(
      name: 'GaamtachiWidget',
      androidName: 'GaamtachiWidget',
    );
  }

  /// Pick a neutral phrase for the current locale.
  static String pickPhrase(String locale) {
    final list = locale == 'vi' ? _Phrases.vi : _Phrases.en;
    return list[_random.nextInt(list.length)];
  }

  /// Determine the pet mood from the current home state string.
  ///
  /// Happy: doseDue, injection, eventReady
  /// Waiting: waiting, dayMissed, away, paused
  /// First day defaults to happy (no dose yet).
  static String moodFromHomeState(String homeState) {
    switch (homeState) {
      case 'doseDue':
      case 'injection':
      case 'eventReady':
      case 'firstDay':
        return 'happy';
      case 'waiting':
      case 'dayMissed':
      case 'away':
      case 'paused':
        return 'waiting';
      default:
        return 'happy';
    }
  }

  /// Map the species string to a drawable/image name for the native widget.
  static String petImageName(String species, String mood) {
    final s = species == 'cat' ? 'cat' : 'dog';
    return 'widget_pet_${s}_$mood';
  }
}
