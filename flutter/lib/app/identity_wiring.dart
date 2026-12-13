import 'dart:io' show Platform;

import '../services/auth/advisor_session.dart';
import '../services/auth/apple_identity.dart';
import '../services/auth/google_identity.dart';
import '../services/auth/identity.dart';
import 'advisor_config.dart';

export 'advisor_config.dart';

final GoogleIdentity _google = GoogleIdentity(
  serverClientId: kGoogleOAuthClientId,
);

const bool kAppleSignInEnabled = bool.fromEnvironment(
  'APPLE_SIGN_IN_ENABLED',
  defaultValue: false,
);

Map<IdentityKind, IdentityPort> advisorIdentitiesForPlatform({
  required bool isIOS,
  required bool googleConfigured,
  required bool appleSignInEnabled,
  IdentityPort? googleIdentity,
  IdentityPort? appleIdentity,
}) => {
  if (googleConfigured) IdentityKind.google: googleIdentity ?? _google,
  if (isIOS && appleSignInEnabled)
    IdentityKind.apple: appleIdentity ?? const AppleIdentity(),
};

AdvisorSession openAdvisorSession() => AdvisorSession(
  baseUrl: kAdvisorBaseUrl,
  identities: advisorIdentitiesForPlatform(
    isIOS: Platform.isIOS,
    googleConfigured: kGoogleOAuthClientId.trim().isNotEmpty,
    appleSignInEnabled: kAppleSignInEnabled,
  ),
  store: SecureSessionStore(),
);
