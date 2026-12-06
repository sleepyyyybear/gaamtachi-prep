import 'dart:io' show Platform;

import '../data/backup/backup_provider.dart';
import '../data/backup/backup_service.dart';
import '../data/backup/backup_state.dart';
import '../data/backup/cloudkit_backup_provider.dart';
import '../data/backup/drive_backup_provider.dart';
import '../data/key_vault.dart';
import '../data/sqlcipher_event_repository.dart';
import '../services/auth/advisor_session.dart';
import 'advisor_config.dart';
import 'backup_flags.dart';
export 'advisor_config.dart';
export 'backup_flags.dart';
import '../services/auth/apple_identity.dart';
import '../services/auth/google_identity.dart';
import '../services/auth/identity.dart';

final GoogleIdentity _google = GoogleIdentity(
  serverClientId: kGoogleOAuthClientId,
);

// Apple sign-in stays off until its provider flow has been tested.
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

/// Where this phone can keep a backup: Google Drive on every phone, iCloud on iPhones.
List<BackupProviderKind> backupChoicesForPlatform({
  required bool isIOS,
  bool backupEnabled = kBackupEnabled,
}) => !backupEnabled
    ? const []
    : isIOS
    ? const [BackupProviderKind.drive, BackupProviderKind.icloud]
    : const [BackupProviderKind.drive];

List<BackupProviderKind> backupChoicesForThisPhone() =>
    backupChoicesForPlatform(isIOS: Platform.isIOS);

/// Opens the person's cloud storage. With [interactive] it may show Google's account and
/// permission sheets first; without it, a missing permission throws [BackupAuthLost] so a
/// background job never opens a screen.
Future<BackupProvider> openBackupProvider(
  BackupProviderKind kind, {
  required bool interactive,
}) async {
  if (!kBackupEnabled) {
    throw StateError('Cloud backup is not available in this build.');
  }
  switch (kind) {
    case BackupProviderKind.drive:
      if (interactive) await _google.driveAccessToken(interactive: true);
      return DriveBackupProvider(
        accessToken: () => _google.driveAccessToken(interactive: false),
      );
    case BackupProviderKind.icloud:
      return CloudKitBackupProvider();
  }
}

/// Builds the backup service from what is on the phone. The app and the background job
/// both call this, so they always talk to the same database, keys and provider.
Future<BackupService> openBackupService() async {
  final repo = await SqlCipherEventRepository.open(SecureKeyVault());
  return BackupService(
    repo: repo,
    providerFor: openBackupProvider,
    store: SecureBackupStore(),
    keys: SecureBackupKeyStore(),
  );
}

/// The Advisor's session: configured Google, and Apple on iPhones when enabled for testing.
AdvisorSession openAdvisorSession() => AdvisorSession(
  baseUrl: kAdvisorBaseUrl,
  identities: advisorIdentitiesForPlatform(
    isIOS: Platform.isIOS,
    googleConfigured: kGoogleOAuthClientId.trim().isNotEmpty,
    appleSignInEnabled: kAppleSignInEnabled,
  ),
  store: SecureSessionStore(),
);
