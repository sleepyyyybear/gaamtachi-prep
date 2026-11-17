import 'package:url_launcher/url_launcher.dart';

import '../domain/clinic.dart';

/// Opens the phone's dialer with a number filled in. The user still presses call.
abstract class PhoneDialer {
  /// Returns false if the number is not dialable or the device cannot call.
  Future<bool> dial(String number);
}

class NoopPhoneDialer implements PhoneDialer {
  const NoopPhoneDialer();
  @override
  Future<bool> dial(String number) async => false;
}

class RecordingPhoneDialer implements PhoneDialer {
  final List<String> dialed = <String>[];
  @override
  Future<bool> dial(String number) async {
    dialed.add(number);
    return true;
  }
}

class UrlLauncherDialer implements PhoneDialer {
  const UrlLauncherDialer();
  @override
  Future<bool> dial(String number) async {
    final s = ClinicDirectory.dialString(number);
    if (s.length < 3) return false; // placeholders like [PHONE] have no digits
    return launchUrl(Uri(scheme: 'tel', path: s));
  }
}
