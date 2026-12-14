import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/sign_in_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('gaamtachi/privacy');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('parses native values and trims the Google client ID', () {
    expect(
      SignInConfig.fromPlatformData({
        'googleServerClientId': ' web-client-id ',
        'appleSignInEnabled': true,
        'advisorBaseUrl': ' https://gaamtachi-prep.pages.dev/ ',
      }),
      const SignInConfig(
        googleServerClientId: 'web-client-id',
        appleSignInEnabled: true,
        advisorBaseUrl: 'https://gaamtachi-prep.pages.dev/',
      ),
    );
  });

  test('malformed native values disable both providers', () {
    expect(
      SignInConfig.fromPlatformData({
        'googleServerClientId': 42,
        'appleSignInEnabled': 'true',
        'advisorBaseUrl': 42,
      }),
      const SignInConfig(),
    );
    expect(SignInConfig.fromPlatformData(null), const SignInConfig());
  });

  test('loads native values over the platform channel', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getSignInConfig');
      return {
        'googleServerClientId': 'native-client-id',
        'appleSignInEnabled': false,
        'advisorBaseUrl': 'https://gaamtachi-prep.pages.dev',
      };
    });

    expect(
      await loadNativeSignInConfig(),
      const SignInConfig(
        googleServerClientId: 'native-client-id',
        advisorBaseUrl: 'https://gaamtachi-prep.pages.dev',
      ),
    );
  });

  test('malformed Advisor base URLs fall back to the safe placeholder', () {
    final config = SignInConfig.fromPlatformData({
      'advisorBaseUrl': 'http://insecure.example',
    });

    expect(config.advisorBaseUrlUri.host, 'advisor.example.invalid');
  });

  test('missing native channel safely disables sign-in', () async {
    expect(await loadNativeSignInConfig(), const SignInConfig());
  });
}
