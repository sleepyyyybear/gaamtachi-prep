import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/models/device_profile.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/model_setup.dart';

Widget setupHost(AppStore store, Widget child, {AppLang lang = AppLang.en}) =>
    StoreScope(
      store: store,
      child: LangScope(
        lang: lang,
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );

void main() {
  setUp(() => L10n.lang = AppLang.en);

  testWidgets('keeps setup pending until the bundle and models are ready', (
    tester,
  ) async {
    final store = AppStore(
      seedDemo: false,
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
    );
    final bundleReady = Completer<void>();
    final modelsReady = Completer<bool>();
    var bundleInstalled = false;
    var modelsPrepared = false;
    var setupReady = false;

    await tester.pumpWidget(
      setupHost(
        store,
        ModelSetupPanel(
          installBundle: (_) async {
            await bundleReady.future;
            bundleInstalled = true;
          },
          prepareModels: (_) async {
            modelsPrepared = true;
            return modelsReady.future;
          },
          verifyModels: (_) async => true,
          onReady: () => setupReady = true,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Your device is ready.'), findsNothing);
    expect(bundleInstalled, isFalse);

    bundleReady.complete();
    await tester.pump();
    await tester.pump();
    expect(bundleInstalled, isTrue);
    expect(modelsPrepared, isTrue);
    expect(find.text('Your device is ready.'), findsNothing);

    modelsReady.complete(true);
    await tester.pump();
    await tester.pump();
    expect(find.text('Your device is ready.'), findsOneWidget);
    expect(setupReady, isTrue);
    store.dispose();
  });

  testWidgets('localizes the setup page in Vietnamese', (tester) async {
    final store = AppStore(
      seedDemo: false,
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
    );
    store.setLanguage(AppLang.vi);

    await tester.pumpWidget(
      setupHost(
        store,
        ModelSetupPanel(
          installBundle: (_) async {},
          prepareModels: (_) async => true,
          verifyModels: (_) async => true,
        ),
        lang: AppLang.vi,
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.text('Đang chuẩn bị thiết bị của bạn'), findsOneWidget);
    expect(find.text('Xác minh và giải nén gói kiến thức'), findsOneWidget);
    expect(
      find.text('Tải xuống và xác minh các mô hình ngôn ngữ'),
      findsOneWidget,
    );
    expect(find.text('Thiết bị của bạn đã sẵn sàng.'), findsOneWidget);
    expect(find.text('Tiếp tục'), findsNothing);
    store.dispose();
  });

  testWidgets('shows generic localized setup and download progress', (
    tester,
  ) async {
    final bundleSetup = Completer<void>();
    final modelSetup = Completer<bool>();
    final store = AppStore(
      seedDemo: false,
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
    );
    store.setLanguage(AppLang.vi);

    await tester.pumpWidget(
      setupHost(
        store,
        ModelSetupPanel(
          installBundle: (_) => bundleSetup.future,
          prepareModels: (_) {
            store.isDownloadingModel = true;
            store.modelDownloadProgress = 0.4;
            store.modelDownloadStatus = 'Downloading language models…';
            store.notifyListeners();
            return modelSetup.future;
          },
          verifyModels: (_) async => true,
        ),
        lang: AppLang.vi,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Đang thiết lập gói kiến thức…'), findsOneWidget);

    bundleSetup.complete();
    await tester.pump();
    await tester.pump();

    expect(find.text('Đang tải các mô hình ngôn ngữ…'), findsOneWidget);
    expect(find.textContaining('.gguf'), findsNothing);

    modelSetup.complete(true);
    await tester.pump();
    await tester.pump();
    store.dispose();
  });

  testWidgets('shows retry and does not continue when model setup fails', (
    tester,
  ) async {
    final store = AppStore(
      seedDemo: false,
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
    );
    await tester.pumpWidget(
      setupHost(
        store,
        ModelSetupPanel(
          installBundle: (_) async {},
          prepareModels: (_) async => false,
          verifyModels: (_) async => false,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    store.dispose();
  });

  testWidgets(
    'does not download models if the bundle fails compatibility checks',
    (tester) async {
      var modelsPrepared = false;
      final store = AppStore(
        seedDemo: false,
        modelManifestJson: '{}',
        installModelBundle: () async {},
        isModelBundleInstalled: () async => false,
      );
      await tester.pumpWidget(
        setupHost(
          store,
          ModelSetupPanel(
            installBundle: (_) async {},
            prepareModels: (_) async {
              modelsPrepared = true;
              return true;
            },
            verifyModels: (_) async => true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(modelsPrepared, isFalse);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);
      store.dispose();
    },
  );

  testWidgets('shows an unavailable state without setup support', (
    tester,
  ) async {
    var setupAttempted = false;
    final store = AppStore(
      seedDemo: false,
      deviceProfile: const DeviceProfile(
        platform: DevicePlatformKind.android,
        totalMemoryMb: 4096,
        hasArmDotProd: false,
      ),
      modelManifestJson: '{}',
      installModelBundle: () async => setupAttempted = true,
      isModelBundleInstalled: () async => true,
    );
    await tester.pumpWidget(
      setupHost(
        store,
        ModelSetupPanel(
          installBundle: (_) async => setupAttempted = true,
          prepareModels: (_) async {
            setupAttempted = true;
            return true;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      find.text('On-device Gaâmtachi chat is not available on this device.'),
      findsOneWidget,
    );
    expect(setupAttempted, isFalse);
    expect(find.text('Try again'), findsNothing);
    store.dispose();
  });

  testWidgets('directly opened model setup runs without a build opt-in', (
    tester,
  ) async {
    var bundleInstalled = false;
    var modelsPrepared = false;
    final store = AppStore(
      seedDemo: false,
      deviceProfile: const DeviceProfile(
        platform: DevicePlatformKind.linux,
        totalMemoryMb: 8192,
      ),
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
    );
    await tester.pumpWidget(
      setupHost(
        store,
        ModelSetupPanel(
          installBundle: (_) async => bundleInstalled = true,
          prepareModels: (_) async {
            modelsPrepared = true;
            return true;
          },
          verifyModels: (_) async => true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(bundleInstalled, isTrue);
    expect(modelsPrepared, isTrue);
    expect(find.text('Your device is ready.'), findsOneWidget);
    store.dispose();
  });

  testWidgets('missing sign-in provider keeps the user on the welcome screen', (
    tester,
  ) async {
    final store = AppStore(
      seedDemo: false,
      modelManifestJson: '{}',
      installModelBundle: () async {},
      isModelBundleInstalled: () async => true,
    );
    await tester.pumpWidget(
      StoreScope(
        store: store,
        child: LangScope(
          lang: AppLang.en,
          child: MaterialApp(
            routes: {
              '/modelSetup': (_) =>
                  const Scaffold(body: Text('Legacy model setup')),
              R.companion: (_) =>
                  const Scaffold(body: Text('Companion onboarding')),
            },
            home: const Scaffold(body: WLogin()),
          ),
        ),
      ),
    );

    expect(
      find.text('Sign-in is not available in this build.'),
      findsOneWidget,
    );
    expect(find.text('Continue without signing in'), findsNothing);
    expect(find.text('Companion onboarding'), findsNothing);
    expect(find.text('Legacy model setup'), findsNothing);
    store.dispose();
  });
}
