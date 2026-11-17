import 'package:flutter/services.dart';

/// Keeps the app out of screenshots and the recent-apps picture while the setting
/// "Hide the app when I leave it" is on. Someone looking at a shared phone or
/// the app switcher should not see doses, dates or chats.
///
/// Android: the window is marked secure by a few lines in MainActivity (written by
/// `platform/apply.py`). iOS has no such switch; the app covers itself with a plain
/// screen when it stops being active (see `WPrivacyCover`), which is what the
/// system picture is taken from.
abstract class PrivacyScreen {
  Future<void> setSecure(bool on);
}

class NoopPrivacyScreen implements PrivacyScreen {
  const NoopPrivacyScreen();
  @override
  Future<void> setSecure(bool on) async {}
}

/// For tests: remembers what it was told.
class RecordingPrivacyScreen implements PrivacyScreen {
  final List<bool> calls = <bool>[];
  @override
  Future<void> setSecure(bool on) async => calls.add(on);
}

class ChannelPrivacyScreen implements PrivacyScreen {
  const ChannelPrivacyScreen();
  static const MethodChannel _channel = MethodChannel('gaamtachi/privacy');

  @override
  Future<void> setSecure(bool on) async {
    try {
      await _channel.invokeMethod<void>('setSecure', {'on': on});
    } on MissingPluginException {
      // iOS, tests and desktop: nothing to do natively.
    } on PlatformException {
      // Never let a privacy nicety stop the app.
    }
  }
}
