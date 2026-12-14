import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:google_sign_in/google_sign_in.dart';

import '../data/clinic_directory_service.dart';
import '../data/clinical_config_service.dart';
import '../data/key_vault.dart';
import '../data/backup/backend_backup_sync.dart';
import '../data/backup/backend_backup_state.dart';
import '../data/web_event_repository.dart';
import '../domain/clinical_config.dart';
import '../security/signed_envelope.dart';
import '../security/trusted_keys.dart';
import '../services/auth/advisor_session.dart';
import '../services/auth/google_web_identity.dart';
import '../services/auth/identity.dart';
import '../services/http_advisor_gateway.dart';
import '../services/phone_dialer.dart';
import '../services/pin_guard.dart';
import '../store/app_store.dart';
import 'advisor_config.dart';
import 'web_config.dart';

/// Builds the app for the browser (Flutter web). Same store, screens and rules as the phone
/// app; what the browser cannot do is switched off instead of faked:
///
/// - Log: encrypted entries in the browser's storage ([WebEventRepository]). Weaker than the
///   phone's keystore: anyone who can use this browser profile can read it.
/// - Reminders: none. A web page cannot wake itself at dose time when it is closed.
/// - Account history sync: sign-in enables sync while the page is active.
/// - Advisor sign-in: Google is available when the same-origin runtime config supplies a client ID.
/// - On-device safety models: off. The written safety rules still run.
/// - Background jobs: none. The web build does not schedule work while closed.
/// - Microphone, screen-capture blocking: none.
///
/// To put the web build on a server, see the README ("Web").
Future<AppStore> openProductionStore() async {
  final repo = await WebEventRepository.open(SecureKeyVault());
  final runtimeConfig = await loadWebRuntimeConfig();
  final advisorBaseUrl = runtimeConfig.advisorBaseUrlUri;
  GoogleWebIdentity? googleIdentity;
  if (runtimeConfig.googleWebClientId.isNotEmpty) {
    final google = GoogleSignIn.instance;
    try {
      await google.initialize(clientId: runtimeConfig.googleWebClientId);
      googleIdentity = GoogleWebIdentity(
        clientId: runtimeConfig.googleWebClientId,
        idTokens: google.authenticationEvents
            .where((event) => event is GoogleSignInAuthenticationEventSignIn)
            .map(
              (event) => (event as GoogleSignInAuthenticationEventSignIn)
                  .user
                  .authentication
                  .idToken,
            ),
        signOut: google.signOut,
      );
    } on Exception {
      googleIdentity = null;
    }
  }
  final identities = googleIdentity == null
      ? const <IdentityKind, IdentityPort>{}
      : <IdentityKind, IdentityPort>{IdentityKind.google: googleIdentity};
  final session = AdvisorSession(
    baseUrl: advisorBaseUrl,
    identities: identities,
    store: SecureSessionStore(),
  );
  final store = AppStore(
    repo: repo,
    backendBackup: BackendBackupSync(
      repo: repo,
      session: session,
      stateStore: SecureBackendBackupStateStore(),
    ),
    session: session,
    advisor: HttpAdvisorGateway(
      baseUrl: advisorBaseUrl,
      token: session.token,
      onUnauthorized: session.expire,
      cloudTriageEnabled: kAdvisorDecisionRouterEnabled,
    ),
    // The signed clinic list and settings are public data; the browser keeps them in memory
    // and fetches them again on each visit.
    clinicService: ClinicDirectoryService(
      cache: InMemoryClinicCache(),
      source: HttpClinicSource(
        advisorApiUrl('/v1/clinics.signed.json', baseUrl: advisorBaseUrl),
      ),
      verifier: const SignedEnvelope(kTrustedKeys),
    ),
    configService: ClinicalConfigService(
      cache: InMemoryClinicCache(),
      source: HttpClinicSource(
        advisorApiUrl(
          '/v1/clinical-config.signed.json',
          baseUrl: advisorBaseUrl,
        ),
      ),
      verifier: const SignedEnvelope(kTrustedKeys),
      baseline: const ClinicalConfig(),
    ),
    dialer: const UrlLauncherDialer(),
    pin: PinGuard(SecurePinStorage()),
    petPin: PinGuard(SecurePinStorage(), prefix: 'petpin'),
    seedDemo: false,
    clock: DateTime.now,
  );
  await store.hydrate();
  await store.loadPin();
  store.useDeviceLanguage(PlatformDispatcher.instance.locale.languageCode);
  await store.loadConfig();
  await store.loadClinics();
  unawaited(store.syncBackendBackup(startNewHistoryIfEmpty: true));
  return store;
}
