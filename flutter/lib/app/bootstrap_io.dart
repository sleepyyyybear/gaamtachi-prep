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
import '../services/background_backup.dart';
import '../services/workmanager_background_backup.dart';
import '../store/app_store.dart';
import 'advisor_config.dart';
import 'backup_wiring.dart';

/// Builds the real app for Android and iOS: SQLCipher log, background backup, local reminders,
/// on-device models. The browser build has its own, in `bootstrap_web.dart`.
Future<AppStore> openProductionStore() async {
  final modelManifestJson = await rootBundle.loadString(kModelManifestAsset);

  // Run service initializations in parallel to reduce startup latency
  final backupFuture = openBackupService();
  final reminders = LocalNotificationsScheduler();
  final remindersInitFuture = reminders.init();
  final BackgroundBackup background = kBackupEnabled
      ? const WorkmanagerBackgroundBackup()
      : const NoopBackgroundBackup();
  final backgroundInitFuture = background.init();

  final backup = await backupFuture;
  final repo = backup.repo;
  final session = openAdvisorSession();
  await Future.wait([remindersInitFuture, backgroundInitFuture]);
  final rnd = Random.secure();
  final store = AppStore(
    repo: repo,
    reminders: reminders,
    backup: kBackupEnabled ? backup : null,
    backupChoices: backupChoicesForThisPhone(),
    session: session,
    background: background,
    // TODO(backend): the real URL of the published clinic list.
    clinicService: ClinicDirectoryService(
      cache: FileClinicCache(),
      source: HttpClinicSource(
        Uri.parse('https://clinics.example.invalid/v1/clinics.signed.json'),
      ),
      verifier: const SignedEnvelope(kTrustedKeys),
    ),
    configService: ClinicalConfigService(
      cache: FileClinicCache(name: 'clinical-config.json'),
      source: HttpClinicSource(
        Uri.parse(
          'https://clinics.example.invalid/v1/clinical-config.signed.json',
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
      baseUrl: kAdvisorBaseUrl,
      token: session.token,
      onUnauthorized: session.expire,
      cloudTriageEnabled: kAdvisorDecisionRouterEnabled,
    ),
    // 1 to 20 minutes, so upload timing does not mirror when a dose was logged.
    backupJitter: () => Duration(seconds: 60 + rnd.nextInt(19 * 60)),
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
  if (kBackupEnabled) {
    unawaited(
      store.syncBackup(),
    ); // learns at once if another phone became the active one
  }
  return store;
}
