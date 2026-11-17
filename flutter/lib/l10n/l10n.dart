import 'package:flutter/widgets.dart';

import 'tr.dart';

export 'tr.dart';

/// Rebuilds everything under it when the language changes, so a const screen
/// that does not otherwise depend on the store still updates.
class LangScope extends InheritedWidget {
  const LangScope({super.key, required this.lang, required super.child});
  final AppLang lang;

  static AppLang of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LangScope>()?.lang ?? L10n.lang;

  @override
  bool updateShouldNotify(LangScope old) => old.lang != lang;
}

extension TrContext on BuildContext {
  /// Translates [key] and registers this widget to rebuild on a language change.
  String tr(String key, [Map<String, Object?>? args]) {
    LangScope.of(this);
    return translate(key, args);
  }
}

/// Same as the top-level `tr`, reachable from inside the extension.
String translate(String key, [Map<String, Object?>? args]) => tr(key, args);
