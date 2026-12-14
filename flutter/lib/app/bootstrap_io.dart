import 'dart:async';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/services.dart';
import '../data/clinic_directory_service.dart';
import '../data/clinical_config_service.dart';
import '../data/file_clinic_cache.dart';
import '../domain/clinical_config.dart';
import '../models/model_catalog.dart';
import '../security/signed_envelope.dart';
import '../security/trusted_keys.dart';
import '../services/http_advisor_gateway.dart';
import '../services/bundled_zvec.dart';
import '../services/local_notifications_scheduler.dart';
import '../services/phone_dialer.dart';
import '../services/pin_guard.dart';
import '../services/privacy_screen.dart';
import '../services/speech_recognizer.dart';
import '../data/backup/backend_backup_sync.dart';
import '../data/backup/backend_backup_state.dart';
import '../data/key_vault.dart';
import '../data/sqlcipher_event_repository.dart';
import '../store/app_store.dart';
import 'identity_wiring.dart';

/// Builds the real app for Android and iOS: SQLCipher log, local reminders,
/// on-device models. The browser build has its own, in `bootstrap_web.dart`.
Future<AppStore> openProductionStore() async {
  final signInConfig = await loadNativeSignInConfig();
  final modelManifestJson = await rootBundle.loadString(kModelManifestAsset);

  final repo = await SqlCipherEventRepository.open(SecureKeyVault());
  final reminders = LocalNotificationsScheduler();
  await reminders.init();
  final advisorBaseUrl = signInConfig.advisorBaseUrlUri;
  final session = openAdvisorSession(signInConfig: signInConfig);
  final rnd = Random.secure();
  final store = AppStore(
    repo: repo,
    reminders: reminders,
    backendBackup: BackendBackupSync(
      repo: repo,
      session: session,
      stateStore: SecureBackendBackupStateStore(),
    ),
    session: session,
    clinicService: ClinicDirectoryService(
      cache: FileClinicCache(),
      source: HttpClinicSource(
        advisorApiUrl('/v1/clinics.signed.json', baseUrl: advisorBaseUrl),
      ),
      verifier: const SignedEnvelope(kTrustedKeys),
    ),
    configService: ClinicalConfigService(
      cache: FileClinicCache(name: 'clinical-config.json'),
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
    privacy: const ChannelPrivacyScreen(),
    speech: SpeechToTextRecognizer(),
    pin: PinGuard(SecurePinStorage()),
    petPin: PinGuard(SecurePinStorage(), prefix: 'petpin'),
    advisor: HttpAdvisorGateway(
      baseUrl: advisorBaseUrl,
      token: session.token,
      onUnauthorized: session.expire,
      cloudTriageEnabled: kAdvisorDecisionRouterEnabled,
    ),
    // 1 to 20 minutes, so upload timing does not mirror when a dose was logged.
    backendBackupJitter: () => Duration(seconds: 60 + rnd.nextInt(19 * 60)),
    seedDemo: false,
    clock: DateTime.now,
    modelManifestJson: modelManifestJson,
    installModelBundle: () async {
      await installBundledZvec();
    },
    isModelBundleInstalled: () => isBundledZvecInstalled(),
  );
  await store.hydrate();
  store.useDeviceLanguage(PlatformDispatcher.instance.locale.languageCode);
  await Future.wait([
    store.loadPin(), // opens locked when a PIN is set
    store
        .loadConfig(), // accepted settings now, check for a newer signed file in the background
    store.loadClinics(), // cached list now, refresh in the background
  ]);
  unawaited(store.syncBackendBackup(startNewHistoryIfEmpty: true));
  return store;
}
