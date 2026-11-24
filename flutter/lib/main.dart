import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';
import 'app/routes.dart';
import 'domain/events.dart';
import 'services/home_widget_service.dart';

/// Real app: encrypted event log, device clock, no demo seed. Android, iOS and the browser.
/// For the clickable prototype with seeded history, use `main_demo.dart`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialise the home-screen widget on supported platforms
  if (Platform.isAndroid || Platform.isIOS) {
    await HomeWidgetService.initialize();
  }

  final store = await openProductionStore();
  final hasAccount = store.log.any((e) => e.type == EventType.accountCreated);

  // Refresh widget on app launch
  if (store.widgetEnabled) {
    await store.refreshWidget();
  }

  runApp(GaamtachiApp(store: store, initialRoute: hasAccount ? R.home : R.main));
}
