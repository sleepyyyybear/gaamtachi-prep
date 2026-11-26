import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/app.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/main.dart' as app_entry;
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/model_setup.dart';

void main() {
  testWidgets(
    'account routing and app startup do not initialize local models',
    (tester) async {
      final store = _LazyStore();
      expect(app_entry.initialRouteForStore(store), R.main);

      await _pumpRoute(tester, store, R.main);
      _expectNoModelInitialization(store);

      store.startWithoutAccount();
      expect(app_entry.initialRouteForStore(store), R.home);
      await _pumpRoute(tester, store, R.home);
      _expectNoModelInitialization(store);
      store.dispose();
    },
  );

  testWidgets(
    'offline and listening variants gate history while AI Advisor stays independent',
    (tester) async {
      final store = _LazyStore();

      for (final route in [R.askOffline, R.askListening]) {
        await _pumpRoute(tester, store, route);
        expect(find.byType(ModelSetupPanel), findsNothing);
        expect(find.byType(WChatLive), findsNothing);
        expect(find.byType(WInputBar), findsOneWidget);
        expect(
          tester.widget<WInputBar>(find.byType(WInputBar)).enabled,
          isFalse,
        );
        _expectNoModelInitialization(store);
      }

      await _pumpRoute(tester, store, R.advisorChat);
      expect(find.byType(ModelSetupPanel), findsNothing);
      expect(find.byType(WChatLive), findsOneWidget);
      expect(tester.widget<WChatLive>(find.byType(WChatLive)).channel, 'ai');
      expect(tester.widget<WInputBar>(find.byType(WInputBar)).enabled, isTrue);
      _expectNoModelInitialization(store);

      await _pumpRoute(tester, store, R.advisorOffline);
      expect(find.byType(ModelSetupPanel), findsNothing);
      expect(find.text('Download offline AI model (~500 MB)'), findsNothing);
      expect(tester.widget<WInputBar>(find.byType(WInputBar)).enabled, isFalse);
      _expectNoModelInitialization(store);

      await _pumpRoute(tester, store, R.performance);
      expect(
        find.text('Set up on-device AI in Gaâmtachi chat'),
        findsOneWidget,
      );
      _expectNoModelInitialization(store);
      store.dispose();
    },
  );
}

Future<void> _pumpRoute(
  WidgetTester tester,
  AppStore store,
  String route,
) async {
  await tester.pumpWidget(
    GaamtachiApp(key: ValueKey(route), store: store, initialRoute: route),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void _expectNoModelInitialization(_LazyStore store) {
  expect(store.setupChecks, 0);
  expect(store.provisionChecks, 0);
  expect(store.provisionedLoads, 0);
  expect(store.downloadAttempts, 0);
}

class _LazyStore extends AppStore {
  _LazyStore() : super(seedDemo: false);

  int setupChecks = 0;
  int provisionChecks = 0;
  int provisionedLoads = 0;
  int downloadAttempts = 0;

  @override
  Future<bool> checkDeviceSetupComplete() async {
    setupChecks++;
    return true;
  }

  @override
  Future<bool> checkModelsProvisioned() async {
    provisionChecks++;
    return true;
  }

  @override
  Future<void> loadProvisionedModels() async {
    provisionedLoads++;
  }

  @override
  Future<bool> downloadAndLoadModels({
    String? repo,
    String? branch,
    Map<String, String>? customFileUrls,
  }) async {
    downloadAttempts++;
    return false;
  }
}
