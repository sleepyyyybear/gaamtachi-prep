import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/routes.dart';
import 'domain/events.dart';
import 'services/home_widget_service.dart';
import 'store/app_store.dart';

String initialRouteForStore(AppStore store) =>
    store.log.any((event) => event.type == EventType.accountCreated)
    ? R.home
    : R.main;

/// Real app: encrypted event log, device clock, no demo seed. Android, iOS and the browser.
/// For the clickable prototype with seeded history, use `main_demo.dart`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialise the home-screen widget on supported platforms
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    await HomeWidgetService.initialize();
  }

  final store = await openProductionStore();

  // Refresh widget on app launch
  if (store.widgetEnabled) {
    await store.refreshWidget();
  }

  runApp(GaamtachiApp(store: store, initialRoute: initialRouteForStore(store)));
}
