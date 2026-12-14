import 'package:flutter/services.dart';

import 'advisor_config.dart';

class SignInConfig {
  const SignInConfig({
    this.googleServerClientId = '',
    this.appleSignInEnabled = false,
    this.advisorBaseUrl = '',
  });

  final String googleServerClientId;
  final bool appleSignInEnabled;
  final String advisorBaseUrl;

  Uri get advisorBaseUrlUri => advisorBaseUrlFrom(advisorBaseUrl);

  @override
  bool operator ==(Object other) =>
      other is SignInConfig &&
      other.googleServerClientId == googleServerClientId &&
      other.appleSignInEnabled == appleSignInEnabled &&
      other.advisorBaseUrl == advisorBaseUrl;

  @override
  int get hashCode =>
      Object.hash(googleServerClientId, appleSignInEnabled, advisorBaseUrl);

  factory SignInConfig.fromPlatformData(Object? data) {
    if (data is! Map) return const SignInConfig();

    final googleServerClientId = data['googleServerClientId'];
    final advisorBaseUrl = data['advisorBaseUrl'];
    return SignInConfig(
      googleServerClientId: googleServerClientId is String
          ? googleServerClientId.trim()
          : '',
      appleSignInEnabled: data['appleSignInEnabled'] == true,
      advisorBaseUrl: advisorBaseUrl is String ? advisorBaseUrl.trim() : '',
    );
  }
}

const MethodChannel _signInConfigChannel = MethodChannel('gaamtachi/privacy');

Future<SignInConfig> loadNativeSignInConfig() async {
  try {
    final data = await _signInConfigChannel.invokeMethod<Object?>(
      'getSignInConfig',
    );
    return SignInConfig.fromPlatformData(data);
  } on MissingPluginException {
    return const SignInConfig();
  } on PlatformException {
    return const SignInConfig();
  }
}
