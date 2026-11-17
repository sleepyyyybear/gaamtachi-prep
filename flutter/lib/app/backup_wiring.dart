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
export 'advisor_config.dart';
import '../services/auth/apple_identity.dart';
import '../services/auth/google_identity.dart';
import '../services/auth/identity.dart';

/// TODO(release): the OAuth "web" client id from the Google Cloud console. The same id goes in
/// the backend's GOOGLE_CLIENT_IDS (with the Android and iOS client ids, if they are used).
const String kGoogleServerClientId = 'REPLACE_ME.apps.googleusercontent.com';

final GoogleIdentity _google = GoogleIdentity(serverClientId: kGoogleServerClientId);

/// Where this phone can keep a backup: Google Drive on every phone, iCloud on iPhones.
List<BackupProviderKind> backupChoicesForThisPhone() =>
    Platform.isIOS ? const [BackupProviderKind.drive, BackupProviderKind.icloud] : const [BackupProviderKind.drive];

/// Opens the person's cloud storage. With [interactive] it may show Google's account and
/// permission sheets first; without it, a missing permission throws [BackupAuthLost] so a
/// background job never opens a screen.
Future<BackupProvider> openBackupProvider(BackupProviderKind kind, {required bool interactive}) async {
  switch (kind) {
    case BackupProviderKind.drive:
      if (interactive) await _google.driveAccessToken(interactive: true);
      return DriveBackupProvider(accessToken: () => _google.driveAccessToken(interactive: false));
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

/// The Advisor's session: Google everywhere, Apple on iPhones.
AdvisorSession openAdvisorSession() => AdvisorSession(
      baseUrl: kAdvisorBaseUrl,
      identities: <IdentityKind, IdentityPort>{
        IdentityKind.google: _google,
        if (Platform.isIOS) IdentityKind.apple: const AppleIdentity(),
      },
      store: SecureSessionStore(),
    );
