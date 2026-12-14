import 'dart:io' show Platform;

import '../services/auth/advisor_session.dart';
import '../services/auth/apple_identity.dart';
import '../services/auth/google_identity.dart';
import '../services/auth/identity.dart';
import 'sign_in_config.dart';

export 'advisor_config.dart';

export 'sign_in_config.dart';

Map<IdentityKind, IdentityPort> advisorIdentitiesForPlatform({
  required bool isIOS,
  required SignInConfig config,
  IdentityPort? googleIdentity,
  IdentityPort? appleIdentity,
}) => {
  if (config.googleServerClientId.trim().isNotEmpty)
    IdentityKind.google:
        googleIdentity ??
        GoogleIdentity(serverClientId: config.googleServerClientId.trim()),
  if (isIOS && config.appleSignInEnabled)
    IdentityKind.apple: appleIdentity ?? const AppleIdentity(),
};

AdvisorSession openAdvisorSession({required SignInConfig signInConfig}) =>
    AdvisorSession(
      baseUrl: signInConfig.advisorBaseUrlUri,
      identities: advisorIdentitiesForPlatform(
        isIOS: Platform.isIOS,
        config: signInConfig,
      ),
      store: SecureSessionStore(),
    );
