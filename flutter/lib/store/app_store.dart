import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/routes.dart';
import '../app/backup_flags.dart';
import '../data/backup/backup_crypto.dart';
import '../data/backup/backup_provider.dart';
import '../data/backup/backup_service.dart';
import '../content/clinics_seed.dart';
import '../data/clinic_directory_service.dart';
import '../data/event_repository.dart';
import '../domain/clinic.dart';
import '../content/shop_catalog.dart';
import '../domain/companion.dart';
import '../domain/pet_name.dart';
import '../data/clinical_config_service.dart';
import '../domain/clinical_config.dart';
import '../domain/clinical_timeline.dart';
import '../domain/clinical_engine.dart';
import '../domain/events.dart';
import '../domain/history.dart';
import '../domain/home_state.dart';
import '../domain/projection.dart';
import '../domain/setup_validation.dart';
import '../models/device_profile.dart';
import '../models/local_llm_engine.dart';
import '../models/model_loader_platform.dart';
import '../models/model_catalog.dart';
import '../services/advisor_gateway.dart';
import '../services/advisor_redactor.dart';
import '../services/edge_advisor_gateway.dart';
import '../services/model_download_service_platform.dart';
import '../services/pet_answerer.dart';
import '../services/rag_knowledge_service.dart';
import '../services/phone_dialer.dart';
import '../services/privacy_screen.dart';
import '../services/speech_recognizer.dart';
import '../services/reminder_planner.dart';
import '../services/auth/advisor_session.dart';
import '../services/auth/identity.dart';
import '../services/background_backup.dart';
import '../services/pin_guard.dart';
import '../services/reminder_scheduler.dart';
import '../services/home_widget_service.dart';
import '../content/help_topics.dart';
import '../content/learning_cards.dart';
import '../services/rule_safety_router.dart';
import '../services/semantic_safety_net.dart';
import '../services/safety_router.dart';
import '../l10n/tr.dart';

/// Returned by an action to mean "do not navigate".
const String kStay = '';

/// What "Log out" did: erased the phone, or could not make the last upload first.
enum LogOutOutcome { done, couldNotUpload }

/// Where the first screen goes after a sign-in: [failed] (stay and show [StartResult.message]),
/// [restore] (a backup was found, ask for the key), or [done] (new or no backup, go on).
enum StartChoice { failed, restore, done }

/// How the app chooses its color theme.
enum AppearanceMode { system, light, dark }

class StartResult {
  const StartResult(this.choice, {this.message, this.kind});
  final StartChoice choice;

  /// Something to tell the person: the reason for [StartChoice.failed], or a note to show
  /// while going on (for example that the backup could not be turned on).
  final String? message;

  /// The provider whose backup was found, for [StartChoice.restore].
  final BackupProviderKind? kind;
}

class ChatMessage {
  const ChatMessage(this.who, this.text);
  final String who; // pet | me | ai
  final String text;
}

/// The single store. Owns the event log, the clock, and the projection.
/// Screens read getters and call actions. Actions append events, never
/// mutate state directly.
class AppStore extends ChangeNotifier {
  AppStore({
    EventRepository? repo,
    ClinicalConfig config = const ClinicalConfig(),
    this.configService,
    this.game = const GameConfig(),
    this.safety = const RuleSafetyRouter(),
    this.lastUploadTimeout = const Duration(seconds: 8),
    this.semantic = const NoSemanticSafetyNet(),
    this.llm,
    this.rag,
    PetAnswerer? pet,
    this.advisor = const StubAdvisorGateway(),
    this.advisorMonthlyLimit = 30,
    this.reminders = const NoopReminderScheduler(),
    BackupService? backup,
    List<BackupProviderKind>? backupChoices,
    this.session,
    this.clinicService,
    this.dialer = const NoopPhoneDialer(),
    this.privacy = const NoopPrivacyScreen(),
    this.speech = const NoopSpeechRecognizer(),
    PinGuard? pin,
    PinGuard? petPin,
    this.background = const NoopBackgroundBackup(),
    this.backupJitter = _noJitter,
    ModelDownloadServicePort? modelDownloader,
    this.petModelLoader,
    DeviceProfile? deviceProfile,
    this.modelManifestJson,
    this.installModelBundle,
    this.isModelBundleInstalled,
    DateTime? start,
    this.clock,
    bool seedDemo = true,
  }) : backup = kBackupEnabled ? backup : null,
       backupChoices = kBackupEnabled
           ? backupChoices ??
                 const <BackupProviderKind>[BackupProviderKind.drive]
           : const <BackupProviderKind>[],
       pinGuard = pin ?? PinGuard(MemoryPinStorage(), iterations: 1000),
       petPinGuard =
           petPin ??
           PinGuard(MemoryPinStorage(), iterations: 1000, prefix: 'petpin'),
       _deviceProfile = deviceProfile ?? DeviceProfiler.current(),
       repo = repo ?? InMemoryEventRepository(),
       timeline = ClinicalTimeline(config),
       pet = pet ?? FaqPetAnswerer.standard(),
       modelDownloader = modelDownloader ?? ModelDownloadService(),
       prototype = seedDemo,
       _base = start ?? DateTime(2026, 10, 23, 20, 5) {
    _baselineSemantic = semantic;
    if (seedDemo) _seed();
    _rebuild();
    _syncReminders();
  }

  final PinGuard pinGuard;
  final BackgroundBackup background;
  final PinGuard petPinGuard;
  final EventRepository repo;
  final DeviceProfile _deviceProfile;

  DeviceProfile get deviceProfile => _deviceProfile;

  LlmBackendType get inferenceBackend =>
      DeviceProfiler.resolveBackend(_deviceProfile);

  /// True for the clickable prototype (demo history, demo clock, Prototype
  /// buttons). False in the real app.
  final bool prototype;

  /// Real device clock in production (`DateTime.now`). Null keeps the fixed
  /// demo clock, which only moves when the Prototype buttons advance it.
  final DateTime Function()? clock;

  /// Which clinical settings applied when. Starts with the built-in settings; a
  /// signed update adds an entry that applies from the moment it arrives.
  ClinicalTimeline timeline;
  final ClinicalConfigService? configService;

  /// The settings in force now.
  ClinicalConfig get config => timeline.at(now);
  final GameConfig game;
  final SafetyRouter safety;

  /// How long signing out waits for its last upload.
  final Duration lastUploadTimeout;

  /// A second look after the rules (optional; off when the model files are not shipped).
  SemanticSafetyNet semantic;
  late final SemanticSafetyNet _baselineSemantic;

  /// Optional on-device generative LLM engine (e.g. VisionPsy2 850M).
  LocalLlmEngine? llm;

  /// Optional precomputed RAG knowledge service (SQLite or Zvec).
  RagKnowledgeService? rag;

  final Future<LoadedModels> Function()? petModelLoader;
  int _petResourceGeneration = 0;
  bool _petSessionActive = false;
  Future<void>? _petUnloadOperation;
  ModelDownloadCancellation? _modelDownloadCancellation;
  int _petActiveGenerations = 0;
  final Set<ChatMessage> _petPendingMessages = <ChatMessage>{};

  bool get petSessionActive => _petSessionActive;

  void beginPetSession() {
    if (_petSessionActive || !supportsPetChat) return;
    _petSessionActive = true;
    _petResourceGeneration++;
    notifyListeners();
  }

  Future<void> unloadPetResources() {
    final runningUnload = _petUnloadOperation;
    if (runningUnload != null) {
      if (_petSessionActive) {
        _petSessionActive = false;
        _petResourceGeneration++;
        _modelDownloadCancellation?.cancel();
        _cancelPetGeneration();
        notifyListeners();
      }
      return runningUnload;
    }

    if (!_petSessionActive &&
        llm == null &&
        rag == null &&
        petPendingAnswer == null) {
      return Future<void>.value();
    }

    _petSessionActive = false;
    _petResourceGeneration++;
    _modelDownloadCancellation?.cancel();
    final engine = llm;
    final knowledge = rag;
    final stopGeneration =
        _petActiveGenerations > 0 || petPendingAnswer != null;
    llm = null;
    rag = null;
    semantic = _baselineSemantic;
    _cancelPetGeneration();

    late final Future<void> operation;
    operation =
        _releasePetResources(
          engine,
          knowledge,
          stopGeneration: stopGeneration,
        ).whenComplete(() {
          if (identical(_petUnloadOperation, operation)) {
            _petUnloadOperation = null;
          }
        });
    _petUnloadOperation = operation;
    notifyListeners();
    return operation;
  }

  void _cancelPetGeneration() {
    petPendingAnswer = null;
    _petActiveGenerations = 0;
    for (final pendingMessage in _petPendingMessages) {
      final index = petChat.indexWhere(
        (message) => identical(message, pendingMessage),
      );
      if (index >= 0) petChat.removeAt(index);
    }
    _petPendingMessages.clear();
  }

  Future<void> _releasePetResources(
    LocalLlmEngine? engine,
    RagKnowledgeService? knowledge, {
    required bool stopGeneration,
  }) async {
    if (engine != null) {
      if (stopGeneration) {
        try {
          await engine.stop();
        } catch (_) {}
      }
      try {
        await engine.dispose();
      } catch (_) {}
    }
    if (knowledge != null) {
      try {
        await knowledge.close();
      } catch (_) {}
    }
  }

  /// The models load after the app has started; the checks switch on when they are ready.
  void useModels({
    SemanticSafetyNet? semantic,
    LocalLlmEngine? llm,
    RagKnowledgeService? rag,
  }) {
    if (semantic != null) this.semantic = semantic;
    if (llm != null) this.llm = llm;
    if (rag != null) this.rag = rag;
  }

  final ModelDownloadServicePort modelDownloader;
  final String? modelManifestJson;
  final Future<void> Function()? installModelBundle;
  final Future<bool> Function()? isModelBundleInstalled;
  bool isDownloadingModel = false;
  double modelDownloadProgress = 0.0;
  String? modelDownloadStatus;
  String? modelDownloadError;

  bool get supportsPetChat =>
      deviceProfile.isSupportedForPetChat(isWeb: kIsWeb);

  bool get supportsDeviceModelSetup =>
      supportsPetChat &&
      modelManifestJson != null &&
      installModelBundle != null &&
      isModelBundleInstalled != null;

  Future<bool> checkModelsProvisioned() async =>
      supportsPetChat && await modelDownloader.isProvisioned();

  Future<bool> checkDeviceSetupComplete() async {
    if (!supportsDeviceModelSetup) return true;
    try {
      if (!await isModelBundleInstalled!()) return false;
      return await checkModelsProvisioned();
    } catch (_) {
      return false;
    }
  }

  Future<void> installBundledModelAssets() async {
    if (!supportsPetChat) {
      throw StateError('Local AI is not supported on this device.');
    }
    final installer = installModelBundle;
    if (installer == null) {
      throw StateError('Bundled model data is not configured.');
    }
    await installer();
  }

  Future<void> loadProvisionedModels() async {
    if (!supportsPetChat) return;
    if (isDownloadingModel) return;
    final generation = _petResourceGeneration;
    final cancellation = ModelDownloadCancellation();
    _modelDownloadCancellation = cancellation;
    isDownloadingModel = true;
    modelDownloadStatus = 'Loading verified models…';
    modelDownloadError = null;
    notifyListeners();

    try {
      final pendingUnload = _petUnloadOperation;
      if (pendingUnload != null) await pendingUnload;
      cancellation.throwIfCancelled();
      if (!_isActivePetSession(generation)) return;

      final models = await _loadPetModels(cancellation: cancellation);
      if (!_isActivePetSession(generation)) {
        await _releasePetResources(
          models.llm,
          models.rag,
          stopGeneration: false,
        );
        return;
      }
      useModels(semantic: models.semantic, llm: models.llm, rag: models.rag);
      modelDownloadStatus = 'Models loaded successfully';
      debugPrint(
        '[model-setup] provisioned load result: '
        'llm=${models.llm != null}, rag=${models.rag != null}; '
        'notes=${models.report.notes.join('; ')}',
      );
    } catch (e) {
      if (cancellation.isCancelled || !_isActivePetSession(generation)) return;
      debugPrint('[model-setup] provisioned load failed: $e');
      modelDownloadError = e.toString();
      modelDownloadStatus = 'Download failed';
    } finally {
      if (identical(_modelDownloadCancellation, cancellation)) {
        _modelDownloadCancellation = null;
      }
      isDownloadingModel = false;
      notifyListeners();
    }
  }

  Future<bool> downloadAndLoadModels({
    String? repo,
    String? branch,
    Map<String, String>? customFileUrls,
  }) async {
    if (!supportsPetChat) return false;
    if (isDownloadingModel) return false;
    final generation = _petResourceGeneration;
    final pendingUnload = _petUnloadOperation;
    if (pendingUnload != null) await pendingUnload;
    if (!_isActivePetSession(generation)) return false;

    isDownloadingModel = true;
    final cancellation = ModelDownloadCancellation();
    _modelDownloadCancellation = cancellation;
    modelDownloadProgress = 0.0;
    modelDownloadStatus = 'Starting download…';
    modelDownloadError = null;
    notifyListeners();

    try {
      await modelDownloader.provisionModels(
        repo: repo,
        branch: branch,
        manifestJson: modelManifestJson,
        customFileUrls: {...kModelDownloadUrls, ...?customFileUrls},
        cancellation: cancellation,
        onProgress: (p) {
          if (!_isActivePetSession(generation)) return;
          modelDownloadProgress = p.fraction;
          modelDownloadStatus = 'Downloading language models…';
          notifyListeners();
        },
      );
      if (!_isActivePetSession(generation)) return false;

      modelDownloadStatus = 'Loading models…';
      notifyListeners();

      final m = await _loadPetModels(cancellation: cancellation);
      if (!_isActivePetSession(generation)) {
        await _releasePetResources(m.llm, m.rag, stopGeneration: false);
        return false;
      }
      useModels(semantic: m.semantic, llm: m.llm, rag: m.rag);

      final ready = m.llm != null && m.rag != null;
      debugPrint(
        '[model-setup] load result: llm=${m.llm != null}, '
        'rag=${m.rag != null}; notes=${m.report.notes.join('; ')}',
      );
      modelDownloadStatus = ready
          ? 'Models loaded successfully'
          : 'Required models did not load';
      if (!ready) {
        final details = m.report.notes.isNotEmpty
            ? ' (${m.report.notes.join('; ')})'
            : '';
        modelDownloadError =
            'The required language and knowledge models could not be loaded.$details';
      }
      return ready;
    } catch (e) {
      if (cancellation.isCancelled || !_isActivePetSession(generation)) {
        return false;
      }
      debugPrint('[model-setup] download/load failed: $e');
      modelDownloadError = e.toString();
      modelDownloadStatus = 'Download failed';
      return false;
    } finally {
      if (identical(_modelDownloadCancellation, cancellation)) {
        _modelDownloadCancellation = null;
      }
      isDownloadingModel = false;
      notifyListeners();
    }
  }

  bool _isActivePetSession(int generation) =>
      _petSessionActive && generation == _petResourceGeneration;

  Future<LoadedModels> _loadPetModels({
    ModelDownloadCancellation? cancellation,
  }) =>
      petModelLoader?.call() ??
      loadModels(
        allowUnpinnedManifest: true,
        deviceProfile: deviceProfile,
        cancellation: cancellation,
      );

  final PetAnswerer pet;
  final AdvisorGateway advisor;

  /// Questions a person can send each month. Placeholder until the cost model is set.
  final int advisorMonthlyLimit;
  final ReminderScheduler reminders;

  /// Null in the prototype: the built-in placeholder list is used.
  final ClinicDirectoryService? clinicService;
  final PhoneDialer dialer;
  final PrivacyScreen privacy;
  final SpeechRecognizer speech;
  bool? _secureSent;

  /// Null when cloud backup is disabled or unsupported in this build.
  final BackupService? backup;

  /// Where this phone can keep a backup: Google Drive everywhere, iCloud on iPhones.
  final List<BackupProviderKind> backupChoices;

  bool get backupAvailable =>
      kBackupEnabled && backup != null && backupChoices.isNotEmpty;

  /// The Advisor's server session (Google or Apple sign-in). Null in the prototype and tests
  /// that do not need it: consent is then only recorded on the phone.
  final AdvisorSession? session;

  /// Random wait before an upload so timing does not reveal when a dose was
  /// logged. Zero in tests; minutes in the real app.
  final Duration Function() backupJitter;
  static Duration _noJitter() => Duration.zero;

  final List<AppEvent> _log = <AppEvent>[];
  late Projection p;
  final DateTime _base;
  Duration _offset = Duration.zero;
  int _idCounter = 0;

  bool online = true;
  final Map<String, String> drafts = <String, String>{}; // form fields
  final List<ChatMessage> petChat = <ChatMessage>[
    const ChatMessage(
      'pet',
      'Hi! I can answer questions about taking your pills, but my AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.',
    ),
  ];
  final List<ChatMessage> aiChat = <ChatMessage>[];
  String selectedItem = 'Scarf';
  int selectedPrice = 30;
  String transcript = ''; // voice input result, consumed by the chat input box

  // ---- persistence -----------------------------------------------------------

  Future<void> _writes = Future<void>.value();

  /// Last persistence failure, if any. The UI can show a quiet notice.
  Object? persistError;

  /// Writes run one after another so the stored order matches the emit order.
  void _persist(Future<void> Function() op) {
    _writes = _writes.then((_) => op()).catchError((Object e) {
      persistError = e;
      notifyListeners();
    });
  }

  /// Completes when every queued write has finished (tests, app pause).
  Future<void> flush() => _writes;

  bool? _backgroundScheduled;

  /// Keeps the repeating background job in step with the person's choice: on while backup
  /// is on, off otherwise. Only talks to the system when that answer changes.
  void _syncBackground() {
    if (!backupAvailable) return;
    final want = _backupWanted;
    if (_backgroundScheduled == want) return;
    _backgroundScheduled = want;
    _persist(() => want ? background.schedule() : background.cancel());
  }

  /// Recomputes the reminder plan from the projection and hands it to the
  /// scheduler, which replaces what it had. Cheap, so it runs after every change.
  void _syncReminders() {
    final plans = [
      ...ReminderPlanner(config, followUpDays: followUpsFor(petTone)).plan(
        p,
        now,
        wording: p.settings['reminderText'] as String?,
        enabled: p.settings['remindersHere'] != false,
      ),
    ]; // a copy: the planner may return a const empty list
    final c = checkInAt;
    if (c != null && c.isAfter(now)) plans.add(ReminderPlanner.checkIn(c));
    _persist(() => reminders.sync(plans));
  }

  // ---- signed clinical settings ----------------------------------------------

  /// Loads the settings accepted earlier, then checks for a newer signed file
  /// in the background.
  Future<void> loadConfig() async {
    final svc = configService;
    if (svc == null) return;
    timeline = await svc.load(now);
    _rebuild();
    _syncReminders();
    notifyListeners();
    unawaited(refreshConfig());
  }

  Future<ConfigRefresh> refreshConfig({bool force = false}) async {
    final svc = configService;
    if (svc == null) return ConfigRefresh.skipped;
    final r = await svc.refresh(now, online: online, force: force);
    if (r == ConfigRefresh.updated) {
      timeline = svc.timeline;
      _rebuild();
      _syncReminders();
      notifyListeners();
    }
    return r;
  }

  // ---- clinics and hotline ---------------------------------------------------

  /// The list shown on the clinic screen. Starts as the built-in list, then the
  /// cached one, then any newer one the phone fetched.
  ClinicDirectory directory = kSeedDirectory;

  List<Clinic> get clinicList => directory.clinics;
  String get hotlineNumber => directory.hotline.number;
  bool get clinicsStale => directory.isStale(now);

  /// Shown under the title on the clinic screen.
  String get clinicsNote => tr('Last updated {d}. Works without internet.', {
    'd': _fmtDate(directory.updatedAt),
  });

  /// Opens the dialer with the hotline number. Nothing is logged.
  Future<bool> callHotline() => dialer.dial(directory.hotline.number);
  Future<bool> callEmergency() => dialer.dial(kEmergencyNumber);

  // ---- help card topic -----------------------------------------------------------

  String? _pendingHelpTopic;

  /// The safety router found a topic; the Help card opens on it.
  void _aimHelp(SafetyResult hit) =>
      _pendingHelpTopic = helpTopicForCategory(hit.category);

  /// Read once by the Help card when it opens. A plain tap on Help, with no
  /// message behind it, finds nothing and opens on the first topic, so an old
  /// flag never shows up later.
  String? takePendingHelpTopic() {
    final t = _pendingHelpTopic;
    _pendingHelpTopic = null;
    return t;
  }

  Future<bool> callClinic(String id) {
    for (final c in directory.clinics) {
      if (c.id == id) return dialer.dial(c.phone);
    }
    return Future<bool>.value(false);
  }

  /// Loads the cached list, then refreshes it in the background if due.
  Future<void> loadClinics() async {
    final svc = clinicService;
    if (svc == null) return;
    directory = await svc.load(now);
    notifyListeners();
    unawaited(refreshClinics());
  }

  Future<ClinicRefresh> refreshClinics({bool force = false}) async {
    final svc = clinicService;
    if (svc == null) return ClinicRefresh.skipped;
    final r = await svc.refresh(now, online: online, force: force);
    if (r == ClinicRefresh.updated) {
      directory = svc.current;
      notifyListeners();
    }
    return r;
  }

  // ---- backup ----------------------------------------------------------------

  Timer? _backupTimer;
  bool _backupBusy = false;

  /// Last backup problem, for a quiet notice. Null when fine.
  String? backupNotice;

  /// When this phone last finished a backup in this run of the app (not remembered across
  /// restarts: it only says "recently").
  DateTime? lastBackupAt;

  /// True when backup is set up and on.
  bool get backupIsOn => _backupWanted;

  /// The Settings line: "Off", "On", or "On · last backed up ...".
  String get backupStatus {
    if (!_backupWanted) return tr('Off');
    final t = lastBackupAt;
    return t == null
        ? tr('On')
        : tr('On · last backed up {t}', {'t': _fmtDate(t)});
  }

  /// The last few times coins were earned, newest first.
  List<CoinEntry> get recentCoins {
    final out = <CoinEntry>[];
    final seen = <String>{};
    for (var i = p.coinLog.length - 1; i >= 0 && out.length < 5; i--) {
      final entry = p.coinLog[i];
      if (seen.add(entry.label)) out.add(entry);
    }
    return out;
  }

  // ---- consent history and the journey -------------------------------------------

  List<ConsentLine> get consentHistory => History.consents(_log);

  /// The latest answer for a scope, or null if never asked.
  bool? consentNow(String scope) =>
      p.consent.containsKey(scope) ? p.consent[scope] : null;

  List<JourneyStep> get journey => [
    for (final d in game.milestoneDays)
      JourneyStep(
        d,
        game.milestoneFreezeDays.contains(d),
        p.claimedGifts.contains(d)
            ? JourneyStatus.done
            : (p.pendingGifts.contains(d)
                  ? JourneyStatus.ready
                  : JourneyStatus.ahead),
        d - p.together < 0 ? 0 : d - p.together,
      ),
  ];

  // ---- the companion: which animal, and what it is called ----------------------------

  /// False until the person has picked one at first run (or in Settings). Until then the pet
  /// is the puppy called Gaâmtachi, so people who had the app before see no change.
  bool get companionChosen => p.settings['petSpecies'] != null;

  PetSpecies get petSpecies => PetSpecies.fromId(p.settings['petSpecies']);

  /// The saved name, checked again on every read, so a name that slipped in some other way
  /// (an old backup, a changed word list) can never reach the screen.
  String get petName {
    final v = p.settings['petName'];
    if (v is String) {
      final r = PetNameFilter.check(v);
      if (r.ok) return r.name;
    }
    return L10n.defaultPetName;
  }

  /// Saves species and name together. Returns why the name was refused, or null when saved.
  /// Switching later changes only the picture and the name; days, coins and history stay.
  PetNameProblem? setCompanion(PetSpecies species, String name) {
    final r = PetNameFilter.check(name);
    if (!r.ok) return r.problem;
    setSetting('petSpecies', species.id);
    setSetting('petName', r.name);
    unawaited(refreshWidget());
    return null;
  }

  /// Switch the animal and keep the name.
  void setPetSpecies(PetSpecies species) {
    setSetting('petSpecies', species.id);
    unawaited(refreshWidget());
  }

  // ---- home-screen widget ------------------------------------------------------------------

  /// Whether the home-screen widget is enabled. Off by default.
  bool get widgetEnabled => p.settings['widget'] == true;

  /// The pet mood for the widget: 'happy' when on track, 'waiting' when late/missed/paused.
  String get widgetMood {
    switch (homeState) {
      case HomeState.doseDue:
      case HomeState.injection:
      case HomeState.eventReady:
      case HomeState.firstDay:
        return 'happy';
      case HomeState.waiting:
      case HomeState.dayMissed:
      case HomeState.away:
      case HomeState.paused:
        return 'waiting';
    }
  }

  /// Enable or disable the home-screen widget.
  Future<void> setWidgetEnabled(bool on) async {
    setSetting('widget', on);
    if (on) {
      await _refreshWidget();
    } else {
      await HomeWidgetService.disableWidget();
    }
  }

  /// Refresh the widget with the current species, locale, and mood.
  Future<void> refreshWidget() async {
    if (!widgetEnabled) return;
    await _refreshWidget();
  }

  Future<void> _refreshWidget() async {
    final speciesStr = petSpecies == PetSpecies.cat ? 'cat' : 'dog';
    final localeStr = lang == AppLang.vi ? 'vi' : 'en';
    await HomeWidgetService.updateWidget(
      species: speciesStr,
      locale: localeStr,
      mood: widgetMood,
    );
  }

  // ---- how firm Gaâmtachi is --------------------------------------------------------------

  /// gentle | standard | strict. Only changes how many extra nudges Gaâmtachi sends after a
  /// late dose. The first reminder is always sent, and no clinical rule depends on it.
  String get petTone {
    final v = p.settings['petTone'];
    return v == 'gentle' || v == 'strict' ? v as String : 'standard';
  }

  static int followUpsFor(String tone) =>
      tone == 'gentle' ? 0 : (tone == 'strict' ? 3 : 2);

  void setPetTone(String tone) {
    if (tone != 'gentle' && tone != 'standard' && tone != 'strict') return;
    setSetting('petTone', tone);
  }

  /// The last upload before this phone is wiped. Waits for a sync that is already running,
  /// and gives up after [lastUploadTimeout] so signing out never hangs.
  Future<FinalUpload> _lastUpload() async {
    final b = backup;
    if (b == null || !_backupWanted) return FinalUpload.nothingToDo;
    await flush();
    try {
      return await (() async {
        while (_backupBusy) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        _backupBusy = true;
        try {
          return await b.finalUpload();
        } finally {
          _backupBusy = false;
        }
      })().timeout(lastUploadTimeout);
    } catch (_) {
      return FinalUpload.offline;
    }
  }

  /// "Log out": first a last upload of what was logged since the last backup, then this
  /// phone is erased. If the upload cannot be made the phone is NOT erased, so nothing is
  /// lost without the person saying so; they can try again or log out anyway ([force]).
  Future<LogOutOutcome> logOut({bool force = false}) async {
    final r = await _lastUpload();
    if (!force && (r == FinalUpload.offline || r == FinalUpload.refused)) {
      return LogOutOutcome.couldNotUpload;
    }
    eraseThisPhone();
    return LogOutOutcome.done;
  }

  /// "I forgot my PIN": the same last upload, but it never blocks (the person cannot get in).
  Future<void> eraseThisPhoneAfterUpload() async {
    await _lastUpload();
    eraseThisPhone();
  }

  bool get _backupWanted =>
      backupAvailable &&
      p.consent['backup'] == true &&
      p.settings['backupOn'] != false;

  void _scheduleBackup() {
    if (!_backupWanted || (_backupTimer?.isActive ?? false)) return;
    _backupTimer = Timer(backupJitter(), () => unawaited(syncBackup()));
  }

  /// Turns backup on: signs in with the cloud provider, makes the key, uploads the history.
  /// Returns null on success, else the message to show. Consent to backup is recorded first, so
  /// the log says so. Waits for queued writes so the first upload includes everything.
  Future<String?> enableBackup(BackupProviderKind kind) async {
    final b = backup;
    if (!backupAvailable || !backupChoices.contains(kind) || b == null) {
      return tr('Backup is not available in this build.');
    }
    await flush();
    _backupBusy = true;
    try {
      switch (await b.enable(kind)) {
        case BackupEnable.ok:
          if (p.consent['backup'] != true) setConsent('backup', true);
          if (p.settings['backupOn'] == false) setSetting('backupOn', true);
          backupNotice = null;
          lastBackupAt = now;
          _syncBackground();
          notifyListeners();
          return null;
        case BackupEnable.alreadyExists:
          return tr(
            'A backup from another phone is already in this account. Use "I already have a backup" on the first screen to bring it here.',
          );
        case BackupEnable.authNeeded:
          return tr(
            'Gaâmtachi was not allowed to use your cloud storage. Try again and allow it.',
          );
        case BackupEnable.offline:
          return tr(
            'Could not reach your cloud storage. Nothing was changed. Try again when you are online.',
          );
      }
    } finally {
      _backupBusy = false;
    }
  }

  /// The backup key as grouped text, or null when backup is off.
  Future<String?> backupKeyText() async =>
      backupAvailable ? backup?.keyText() : null;

  /// True once the person tapped that they saved the key.
  Future<bool> backupKeySaved() async =>
      backupAvailable ? await backup!.keySaved() : true;

  Future<void> markBackupKeySaved() async {
    if (!backupAvailable) return;
    await backup!.markKeySaved();
    notifyListeners();
  }

  /// Which provider the backup is in, or null when off.
  Future<BackupProviderKind?> backupProvider() async =>
      backupAvailable ? backup?.provider() : null;

  /// Another phone is the active one for this backup. This phone stopped syncing and shows a
  /// notice; the person chooses ("Use this phone") or ignores it.
  bool backupDisplaced = false;

  /// Takes the active marker back from the other phone, then syncs. Returns a message or null.
  Future<String?> useThisPhone() async {
    final b = backup;
    if (!backupAvailable || b == null) return null;
    _backupBusy = true;
    try {
      final r = await b.useThisPhone();
      if (!r.ok) {
        return tr(
          'Could not reach your cloud storage. Try again when you are online.',
        );
      }
      backupDisplaced = false;
      lastBackupAt = now;
      notifyListeners();
      if (r.pulled > 0) await hydrate();
      return null;
    } finally {
      _backupBusy = false;
    }
  }

  /// Pulls events from other phones and pushes this phone's new ones.
  /// Returns null when backup is off or not set up.
  Future<BackupResult?> syncBackup() async {
    final b = backup;
    if (!backupAvailable ||
        b == null ||
        _backupBusy ||
        !_backupWanted ||
        !await b.isEnabled()) {
      return null;
    }
    _backupBusy = true;
    try {
      await flush();
      final r = await b.sync();
      if (r.error is BackupDisplaced) {
        backupDisplaced = true;
        backupNotice = tr(
          'Another phone is now the active one for your backup. This phone has stopped backing up. You can use this phone again in Settings > Backup.',
        );
        notifyListeners();
        return r;
      }
      if (!r.ok) {
        backupNotice = r.error is BackupCorrupt
            ? tr(
                'Your backup key no longer opens the backup in your cloud storage. Check Settings > Backup.',
              )
            : r.error is BackupAuthLost
            ? tr(
                'Backup needs you to allow cloud storage again. Open Settings > Backup.',
              )
            : r.error is BackupQuotaExceeded
            ? tr(
                'Your cloud storage is full, so the backup could not be saved.',
              )
            : tr('Backup is waiting for a connection.');
        notifyListeners();
      } else {
        backupDisplaced = false;
        lastBackupAt = now;
        if (backupNotice != null) {
          backupNotice = null;
        }
        notifyListeners();
        if (r.pulled > 0) await hydrate(); // another phone added events
      }
      return r;
    } finally {
      _backupBusy = false;
    }
  }

  /// New phone. Returns null on success, else a short message for the user.
  Future<String?> restoreFromBackup(
    BackupProviderKind kind,
    String keyText,
  ) async {
    final b = backup;
    if (!backupAvailable || !backupChoices.contains(kind) || b == null) {
      return tr('Backup is not available in this build.');
    }
    final r = await b.restore(kind, keyText);
    switch (r) {
      case BackupRestore.ok:
        backupDisplaced = false;
        await hydrate();
        return null;
      case BackupRestore.badKey:
        return tr(
          'That key is not complete. Check every group of letters and numbers.',
        );
      case BackupRestore.noBackup:
        return tr('No backup found in this account.');
      case BackupRestore.wrongKey:
        return tr('That key does not open this backup.');
      case BackupRestore.corrupt:
        return tr('This backup could not be read completely.');
      case BackupRestore.authNeeded:
        return tr(
          'Gaâmtachi was not allowed to use your cloud storage. Try again and allow it.',
        );
      case BackupRestore.offline:
        return tr(
          'Could not reach your cloud storage. Nothing was changed. Try again when you are online.',
        );
    }
  }

  /// The key Block Store may have brought to this phone, as text, to fill the restore field.
  Future<String?> suggestedBackupKey() async =>
      backupAvailable ? backup?.keyText() : null;

  /// Removes the backup files from the person's cloud and the key from this phone. Local data
  /// stays. Returns a message when it could not, else null.
  Future<String?> deleteBackup() async {
    final b = backup;
    if (!backupAvailable || b == null) return null;
    try {
      await b.deleteBackup();
      backupNotice = null;
      backupDisplaced = false;
      setSetting('backupOn', false);
      _syncBackground();
      return null;
    } catch (_) {
      backupNotice = tr(
        'Could not reach your cloud storage. Try again when you are online.',
      );
      notifyListeners();
      return backupNotice;
    }
  }

  @override
  void dispose() {
    _backupTimer?.cancel();
    unawaited(unloadPetResources());
    super.dispose();
  }

  /// Saves the user's own reminder wording from the Privacy screen field.
  String saveReminderText() {
    final text = ReminderPlanner.cleanWording(drafts['reminderText']);
    setSetting('reminderText', text);
    return kStay;
  }

  /// Loads the stored log and replays it. Call once after construction when the
  /// store is backed by a real repository, before the first frame.
  Future<void> hydrate() async {
    // The background job may have learned that another phone is the active one. It leaves a
    // note and this is where the app picks it up. Nothing is erased.
    if (backupAvailable && await backup!.wasDisplaced()) backupDisplaced = true;
    final stored = await repo.loadAll();
    _log
      ..clear()
      ..addAll(stored);
    _rebuild();
    _closeMissedSlots();
    _syncReminders();
    _syncBackground();
    notifyListeners();
  }

  /// Clock moved on its own (app resumed, timezone changed, day rolled over).
  void onClockTick() {
    final c = checkInAt;
    if (c != null && !c.isAfter(now)) {
      setSetting('checkIn', false); // it has been sent; switch goes back off
    }
    _closeMissedSlots();
    _syncReminders();
    _syncBackground();
    _scheduleBackup();
    unawaited(
      refreshClinics(),
    ); // only goes to the network when a week has passed
    unawaited(refreshConfig());
    notifyListeners();
  }

  // ---- time -----------------------------------------------------------------

  ClinicalEngine get engine => ClinicalEngine(config);
  DateTime get now => (clock?.call() ?? _base).add(_offset);
  DateTime get currentDue => engine.lastDue(now, p.doseHour, p.doseMinute);
  HomeState get homeState => resolveHome(p, now, engine);
  List<AppEvent> get log => List<AppEvent>.unmodifiable(_log);

  /// Demo only: jump the clock. The real app uses the device clock.
  void advance(Duration d) {
    _offset += d;
    _closeMissedSlots();
    _syncReminders();
    notifyListeners();
  }

  /// Demo only: jump to the next [hour]:[minute].
  void advanceToNext(int hour, int minute) {
    var t = DateTime(now.year, now.month, now.day, hour, minute);
    if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
    advance(t.difference(now));
  }

  void resetDemo() {
    _log.clear();
    _offset = Duration.zero;
    petChat
      ..clear()
      ..add(
        const ChatMessage(
          'pet',
          'Hi! I can answer questions about taking your pills, but my AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.',
        ),
      );
    aiChat.clear();
    _seed();
    _rebuild();
    notifyListeners();
  }

  // ---- reads (screens bind to these) -----------------------------------------

  int get coins => p.coins;
  int get streak => p.streak;
  int get together => p.together;
  int get freezes => p.freezes;
  int get pillsLeft => p.pillsLeft;

  /// Under this many pills the Home box says "Refill soon". A draft number: the real one
  /// belongs with the clinical settings once a clinician sets it.
  static const int refillSoonPills = 7;

  /// "12 pills" (already in the app's language).
  String get supplyValue =>
      tr(p.pillsLeft == 1 ? '{n} pill' : '{n} pills', {'n': p.pillsLeft});

  /// The small line under the supply count.
  String get supplyNote => p.pillsLeft <= 0
      ? tr('None left')
      : p.pillsLeft <= refillSoonPills
      ? tr('Refill soon')
      : tr('Enough for now');
  String get doseTime => _fmt12(p.doseHour, p.doseMinute);
  String get doseStatus {
    if (p.loggedSlots.contains(Projection.day(currentDue))) return tr('Logged');
    final from = p.slotsFrom;
    if (from != null && currentDue.isBefore(from)) return tr('Upcoming');
    return tr('Due now');
  }

  int get rewardCoins => p.lastReward?.coins ?? 0;
  String get rewardLabel => tr(p.lastReward?.label ?? '');
  int get itemPrice => selectedPrice;
  int get itemLeft => p.coins - selectedPrice;
  int get missionUsed => p.missionCoinsByMonth[Projection.month(now)] ?? 0;
  int get giftDays => p.pendingGifts.isEmpty ? 50 : p.pendingGifts.first;
  String get nextInjection =>
      p.nextInjection == null ? tr('Not recorded') : _fmtDate(p.nextInjection!);
  String get pausedSince =>
      p.pausedSince == null ? tr('Not recorded') : _fmtDate(p.pausedSince!);
  bool get hasPendingGift => p.pendingGifts.isNotEmpty;
  bool get advisorConsented => p.consent['advisor'] ?? false;
  bool get advisorUsable =>
      (online || (llm != null && llm!.isLoaded)) && advisorConsented;

  // ---- actions (each one appends events) -------------------------------------

  /// Daily dose. Returns the result route (on time vs late).
  String logDose() {
    final due = currentDue;
    final outcome = engine.classify(due, now);
    _emit(EventType.doseTaken, payload: {'due': due.toIso8601String()});
    unawaited(refreshWidget());
    return outcome == DoseOutcome.onTime ? R.taken : R.takenLate;
  }

  void skipDose([String reason = 'unspecified']) {
    _emit(
      EventType.doseSkipped,
      payload: {'due': currentDue.toIso8601String(), 'reason': reason},
    );
    unawaited(refreshWidget());
  }

  /// Voice input: the transcript goes into the text box. Nothing auto-sends.
  void setTranscript(String t) {
    transcript = t;
    notifyListeners();
  }

  // ---- app PIN ----------------------------------------------------------------
  //
  // The PIN is a door lock for someone holding the unlocked phone. It lives in the
  // keystore (see pin_guard.dart), never in the event log or the backup. The lock screen
  // covers the whole app, but the call buttons for help still work on it.

  bool pinOn = false;

  /// A second PIN that opens the pet-only room instead of the app.
  bool petPinOn = false;

  /// True while only the pet is showing: no doses, schedule, clinics or history. Nothing
  /// is written in this mode, so a person looking over the shoulder learns nothing, and
  /// leaving it asks for the main PIN (when there is one).
  bool petOnly = false;

  /// True while the lock screen is up.
  bool locked = false;

  /// How long the app can be out of sight before it locks again. Short enough to matter,
  /// long enough that a phone call to the hotline does not lock the person out.
  static const Duration lockGrace = Duration(seconds: 30);

  DateTime? _leftAt;

  /// Reads whether a PIN exists. Call once at start: the app opens locked when it does.
  Future<void> loadPin() async {
    pinOn = await pinGuard.hasPin;
    petPinOn = pinOn && await petPinGuard.hasPin;
    locked = pinOn;
    notifyListeners();
  }

  Future<String?> setPin(String pin, String repeat) async {
    final bad = PinGuard.problem(pin);
    if (bad != null) return tr(bad);
    if (pin != repeat) return tr('The two PINs are not the same.');
    await pinGuard.setPin(pin);
    pinOn = true;
    locked = false;
    notifyListeners();
    return null;
  }

  /// Checks a PIN. Returns null when it opened, else the message to show.
  Future<String?> unlock(String pin) async {
    final wait = await pinGuard.waitLeft(now);
    if (wait > Duration.zero) {
      return tr('Too many tries. Try again in {s} seconds.', {
        's': wait.inSeconds + 1,
      });
    }
    // The pet-only PIN looks like any other PIN: it opens the pet room, no message.
    if (petPinOn && await petPinGuard.matches(pin)) {
      petOnly = true;
      locked = false;
      _leftAt = null;
      notifyListeners();
      return null;
    }
    final r = await pinGuard.check(pin, now);
    switch (r.outcome) {
      case PinOutcome.ok:
        locked = false;
        petOnly = false;
        _leftAt = null;
        notifyListeners();
        return null;
      case PinOutcome.waiting:
        return tr('Too many tries. Try again in {s} seconds.', {
          's': r.waitLeft.inSeconds + 1,
        });
      case PinOutcome.wrong:
        return tr(
          'That PIN is not right. {n} tries left before a short wait.',
          {'n': r.triesLeft},
        );
    }
  }

  /// Sets or changes the pet-only PIN. Needs the main PIN, and must be a different PIN.
  Future<String?> setPetPin(String current, String pin, String repeat) async {
    if (!pinOn) return tr('Turn on the PIN lock first.');
    final bad = PinGuard.problem(pin);
    if (bad != null) return tr(bad);
    if (pin != repeat) return tr('The two PINs are not the same.');
    final r = await pinGuard.check(current, now);
    if (!r.ok) return _pinFailed(r);
    if (pin == current) return tr('Use a different PIN from your main one.');
    await petPinGuard.setPin(pin);
    petPinOn = true;
    notifyListeners();
    return null;
  }

  Future<String?> turnOffPetPin(String current) async {
    final r = await pinGuard.check(current, now);
    if (!r.ok) return _pinFailed(r);
    await petPinGuard.clear();
    petPinOn = false;
    notifyListeners();
    return null;
  }

  /// "Hide the health screens": only the pet shows. With a PIN, leaving asks for it.
  void enterPetOnly() {
    petOnly = true;
    cancelListening(notify: false);
    notifyListeners();
  }

  /// Back to the app: asks for the PIN when there is one.
  void leavePetOnly() {
    if (pinOn) {
      lockNow();
    } else {
      petOnly = false;
      notifyListeners();
    }
  }

  /// The wait left before another try, for the lock screen's countdown.
  Future<Duration> pinWaitLeft() => pinGuard.waitLeft(now);

  Future<String?> changePin(String current, String pin, String repeat) async {
    final bad = PinGuard.problem(pin);
    if (bad != null) return tr(bad);
    if (pin != repeat) return tr('The two PINs are not the same.');
    final r = await pinGuard.check(current, now);
    if (!r.ok) return _pinFailed(r);
    if (petPinOn && await petPinGuard.matches(pin)) {
      return tr('Use a different PIN from your pet-only one.');
    }
    await pinGuard.setPin(pin);
    notifyListeners();
    return null;
  }

  Future<String?> turnOffPin(String current) async {
    final r = await pinGuard.check(current, now);
    if (!r.ok) return _pinFailed(r);
    await pinGuard.clear();
    await petPinGuard.clear(); // the pet-only PIN needs the main one
    pinOn = false;
    petPinOn = false;
    locked = false;
    notifyListeners();
    return null;
  }

  String _pinFailed(PinCheck r) => r.outcome == PinOutcome.waiting
      ? tr('Too many tries. Try again in {s} seconds.', {
          's': r.waitLeft.inSeconds + 1,
        })
      : tr('That PIN is not right. {n} tries left before a short wait.', {
          'n': r.triesLeft,
        });

  /// Lock now (also used by "Unlock" on the pet-only room).
  void lockNow() {
    if (!pinOn) return;
    locked = true;
    petOnly = false;
    cancelListening(notify: false);
    notifyListeners();
  }

  /// The app left the front.
  void onLeftApp() => _leftAt ??= now;

  /// The app came back to the front: lock if it was away long enough.
  void onBackInApp() {
    final left = _leftAt;
    _leftAt = null;
    if (pinOn && !locked && left != null && now.difference(left) >= lockGrace) {
      lockNow();
    }
    // Opening the app is also the moment to learn that another phone took the account over.
    if (_backupWanted) unawaited(syncBackup());
  }

  /// "I forgot my PIN": wipes this phone only. The online backup is not touched, so the
  /// person can bring everything back with the backup key. Returns the route to show.
  String eraseThisPhone() {
    _log.clear();
    _persist(repo.clear);
    _persist(() async {
      await pinGuard.clear();
      await petPinGuard.clear();
    });
    unawaited(
      backup?.forgetLocal() ?? Future<void>.value(),
    ); // this phone no longer holds the backup key
    unawaited(
      session?.logout() ?? Future<void>.value(),
    ); // the Advisor session ends here too
    pinOn = false;
    petPinOn = false;
    petOnly = false;
    locked = false;
    petChat.clear();
    aiChat.clear();
    _rebuild();
    _syncReminders();
    _syncBackground();
    notifyListeners();
    return R.main;
  }

  // ---- voice input ----------------------------------------------------------------

  VoiceStatus voiceStatus = VoiceStatus.idle;

  /// What has been heard so far (shown while listening; never stored or sent anywhere).
  String voiceText = '';

  /// True once a listening session has ended and its words are waiting in the chat box.
  bool voiceFinished = false;

  List<String> _voiceAlternates = const [];
  String? _voiceTop; // the text the alternates belong to

  static String _locale(AppLang l) => l == AppLang.vi ? 'vi_VN' : 'en_US';

  /// Starts listening in the app's language. The mic is never open without the listening
  /// screen showing it.
  Future<void> startListening() async {
    if (voiceStatus == VoiceStatus.starting ||
        voiceStatus == VoiceStatus.listening) {
      return;
    }
    voiceText = '';
    voiceFinished = false;
    voiceStatus = VoiceStatus.starting;
    notifyListeners();
    final r = await speech.start(
      locale: _locale(lang),
      onResult: _onVoiceResult,
      onStatus: (s) {
        if (voiceStatus == VoiceStatus.listening ||
            voiceStatus == VoiceStatus.starting) {
          voiceStatus = s;
          notifyListeners();
        }
      },
    );
    // A cancel may have arrived while starting.
    if (voiceStatus == VoiceStatus.starting) voiceStatus = r;
    notifyListeners();
  }

  void _onVoiceResult(VoiceResult r) {
    if (voiceStatus != VoiceStatus.listening &&
        voiceStatus != VoiceStatus.starting) {
      return;
    }
    voiceText = r.text;
    _voiceAlternates = r.alternates;
    if (r.isFinal) {
      _finishVoice();
    } else {
      notifyListeners();
    }
  }

  void _finishVoice() {
    final t = voiceText.trim();
    if (t.isNotEmpty) {
      transcript = t;
      _voiceTop = t;
    }
    voiceStatus = VoiceStatus.idle;
    voiceFinished = true;
    voiceText = '';
    notifyListeners();
  }

  /// Stop pressed: finish and put the words in the chat box.
  Future<void> stopListening() async {
    if (voiceStatus != VoiceStatus.listening) return;
    await speech.stop();
    if (voiceStatus == VoiceStatus.listening) {
      _finishVoice(); // the recognizer gave no final result
    }
  }

  /// Cancel, back button, or the app leaving the front: throw away what was heard.
  /// [notify] is false when the screen is being closed.
  Future<void> cancelListening({bool notify = true}) async {
    if (voiceStatus == VoiceStatus.idle && !voiceFinished) return;
    final wasActive =
        voiceStatus == VoiceStatus.starting ||
        voiceStatus == VoiceStatus.listening;
    voiceStatus = VoiceStatus.idle;
    voiceText = '';
    voiceFinished = false;
    if (wasActive) {
      _voiceAlternates = const [];
      _voiceTop = null;
      await speech.cancel();
    }
    if (notify) notifyListeners();
  }

  /// The candidates the safety router looks at: the text, and the recognizer's other
  /// guesses when the text is exactly what was spoken.
  List<String> _safetyCandidates(String t) => [
    t,
    if (t == _voiceTop) ..._voiceAlternates,
  ];

  void _forgetVoice() {
    _voiceTop = null;
    _voiceAlternates = const [];
  }

  void injectionDone() {
    _emit(EventType.clinicVisit, payload: {'kind': 'injection'});
    startInjection();
  }

  void pauseSchedule() => _emit(EventType.schedulePaused);
  void resumeSchedule() => _emit(EventType.scheduleResumed);
  void stopSchedule() => _emit(EventType.scheduleStopped);

  void planMission() =>
      _emit(EventType.missionPlanned, payload: {'when': 'tonight'});

  /// "I took it" on the mission screen: pre-dose first, then follow-ups.
  String missionTake() {
    if (p.mission.stepsDone == 0) {
      _emit(EventType.missionPreDoseTaken);
    } else {
      _emit(EventType.missionStepTaken);
    }
    switch (p.mission.status) {
      case MissionStatus.complete:
        return R.missionComplete;
      case MissionStatus.onHold:
        return R.missionOffPlan;
      default:
        return kStay;
    }
  }

  /// Exposure logging. The wireframe only asks about the pre-dose 2 to 24
  /// hours before. The other two advice cases are an open item.
  String logExposure(bool preDoseOk) {
    if (p.mission.status == MissionStatus.none) {
      _emit(EventType.missionPlanned);
      if (preDoseOk) _emit(EventType.missionPreDoseTaken);
    }
    _emit(EventType.exposureLogged, payload: {'preDoseOk': preDoseOk});
    return preDoseOk ? R.mission : R.help;
  }

  void missionLate() =>
      _emit(EventType.missionOffPlan, payload: {'why': 'late step'});

  void moodCheckIn([String mood = 'low']) =>
      // only the label is stored, never the words
      _emit(EventType.moodCheckedIn, payload: {'mood': mood});

  // ---- learning cards ----------------------------------------------------------------

  int _cardShift = 0;

  /// The cards that may be shown.
  List<LearningCard> get learningCards => kLearningCards;

  /// Today's card. It changes each day, and "Another card" steps to the next one.
  LearningCard? get todaysCard {
    final all = learningCards;
    if (all.isEmpty) return null;
    final day = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(2026)).inDays;
    return all[(day + _cardShift) % all.length];
  }

  void nextCard() {
    _cardShift++;
    notifyListeners();
  }

  /// True when reading a card today will still pay coins (once a day).
  bool get cardPaysToday => !p.cardDays.contains(Projection.day(now));

  int get cardCoins => game.coinsCard;

  /// Marks today's card as read. Keeps only which card, never anything typed.
  void readCard() {
    final c = todaysCard;
    if (c == null) return;
    _emit(EventType.learningCardRead, payload: {'card': c.id});
  }

  /// The price comes from the catalog; [price] is only used for an item the catalog lacks.
  void selectItem(String name, int price) {
    selectedItem = name;
    selectedPrice = shopItem(name)?.price ?? price;
    notifyListeners();
  }

  /// False when the user cannot afford it yet. The UI says "no rush".
  bool buySelected() {
    if (p.owned.contains(selectedItem) || p.coins < selectedPrice) return false;
    _emit(
      EventType.purchaseMade,
      payload: {'item': selectedItem, 'price': selectedPrice},
    );
    // A new outfit goes straight on: that is the reward.
    final it = shopItem(selectedItem);
    if (it != null && it.wearable) wear(it.name, true);
    return true;
  }

  // ---- what the companion is wearing ----------------------------------------

  /// Names of the outfits being worn, at most one per slot, only ones the person owns.
  /// Stored as one comma-separated setting (item names never contain a comma).
  Set<String> get wearing {
    final v = p.settings['wearing'];
    if (v is! String || v.isEmpty) return const <String>{};
    final out = <String>{};
    final slots = <WearSlot>{};
    for (final n in v.split(',')) {
      final it = shopItem(n);
      if (it == null ||
          !it.wearable ||
          !p.owned.contains(n) ||
          !slots.add(it.slot!)) {
        continue;
      }
      out.add(n);
    }
    return out;
  }

  bool get selectedOwned => p.owned.contains(selectedItem);
  bool get selectedWearable => shopItem(selectedItem)?.wearable ?? false;
  bool get selectedWorn => wearing.contains(selectedItem);

  /// Put an owned outfit on or take it off. Wearing replaces whatever is in the same slot.
  void wear(String name, bool on) {
    final it = shopItem(name);
    if (it == null || !it.wearable || !p.owned.contains(name)) return;
    final now = <String>{...wearing};
    now.removeWhere((n) => shopItem(n)?.slot == it.slot);
    if (on) now.add(name);
    setSetting('wearing', now.join(','));
  }

  void toggleWearSelected() => wear(selectedItem, !selectedWorn);

  void openGift() {
    if (p.pendingGifts.isEmpty) return;
    _emit(EventType.giftOpened, payload: {'days': p.pendingGifts.first});
  }

  /// Demo only: log on-time doses on following days until a gift is waiting.
  String demoMilestone() {
    if (!p.loggedSlots.contains(Projection.day(currentDue))) logDose();
    for (var i = 0; i < 5 && p.pendingGifts.isEmpty; i++) {
      advanceToNext(p.doseHour, p.doseMinute + 5);
      logDose();
    }
    return R.milestone;
  }

  // ---- sign-up and set-up forms -------------------------------------------------

  /// Forms keep what the person typed in [drafts]. A screen asks for the first
  /// problem and shows it; only a clean form turns into an event.
  void touch() => notifyListeners();

  /// "Get started": there is no account to make. A first event marks the start; nothing is
  /// asked and nothing leaves the phone. Backup and the Advisor are separate, later choices.
  void register() {
    _emit(EventType.accountCreated, payload: {'alias': 'friend'});
  }

  String? dailyError() =>
      SetupValidator.nickname(drafts['nickname']) ??
      SetupValidator.time(drafts['time'] ?? '20:00') ??
      SetupValidator.pills(drafts['pills']);

  String? injectionError() =>
      SetupValidator.injectionDates(drafts['lastInj'], drafts['nextInj'], now);

  String? eventError() =>
      SetupValidator.confirmed(drafts['confirmMsm']) ??
      SetupValidator.pills(drafts['pills']);

  static const List<String> _setupKeys = [
    'regimen',
    'nickname',
    'color',
    'shape',
    'time',
    'pills',
    'lastInj',
    'nextInj',
    'remindVisit',
    'confirmMsm',
    'testReminder',
    'testDate',
  ];
  void _clearSetupDrafts() =>
      drafts.removeWhere((k, _) => _setupKeys.contains(k));

  void startDaily() {
    final t = SetupValidator.parseHm(drafts['time'] ?? '20:00') ?? (20, 0);
    _emit(
      EventType.scheduleStarted,
      payload: {
        'regimen': Regimen.daily.name,
        'hour': t.$1,
        'minute': t.$2,
        'pills': int.tryParse((drafts['pills'] ?? '').trim()) ?? 30,
        'nickname': (drafts['nickname'] ?? '').trim(),
        if (drafts['color'] != null) 'color': drafts['color'],
        if (drafts['shape'] != null) 'shape': drafts['shape'],
      },
    );
    _clearSetupDrafts();
  }

  /// Uses the dates from the form. Without them (after "I had my injection")
  /// the next visit is one standard interval from today.
  void startInjection() {
    final next =
        SetupValidator.parseDate(drafts['nextInj']) ??
        now.add(config.injectionInterval);
    _emit(
      EventType.scheduleStarted,
      payload: {
        'regimen': Regimen.injection.name,
        'nextInjection': DateTime(
          next.year,
          next.month,
          next.day,
        ).toIso8601String(),
        if (SetupValidator.parseDate(drafts['lastInj']) != null)
          'lastInjection': drafts['lastInj'],
        'remindVisit': drafts['remindVisit'] != '0',
      },
    );
    _clearSetupDrafts();
  }

  void startEvent() {
    _emit(
      EventType.scheduleStarted,
      payload: {
        'regimen': Regimen.event211.name,
        'pills': int.tryParse((drafts['pills'] ?? '').trim()) ?? 12,
        'testReminder': drafts['testReminder'] != '0',
      },
    );
    _clearSetupDrafts();
  }

  // ---- editing the schedule ---------------------------------------------------

  /// "Daily pill · 8:00 pm", "Injection · next visit Nov 1", "Pills around sex (2-1-1)".
  String get scheduleTitle {
    switch (p.regimen) {
      case Regimen.daily:
        return tr('Daily pill · {t}', {'t': doseTime});
      case Regimen.injection:
        return tr('Injection · next visit {d}', {'d': nextInjection});
      case Regimen.event211:
        return tr('Pills around sex (2-1-1)');
      case null:
        return tr('No schedule yet');
    }
  }

  /// Second line on My PrEP: what the pill looks like, and the supply.
  String get scheduleDetail {
    final look = [
      if (p.pillNickname.isNotEmpty) p.pillNickname,
      if (p.pillColor != null) p.pillColor!.toLowerCase(),
      if (p.pillShape != null) p.pillShape!.toLowerCase(),
    ].join(' · ');
    switch (p.regimen) {
      case Regimen.daily:
      case Regimen.event211:
        final supply = tr('{n} pills left', {'n': p.pillsLeft});
        return look.isEmpty ? supply : '$look · $supply';
      case Regimen.injection:
        return p.remindVisit
            ? tr('Reminder before the visit is on')
            : tr('Reminder before the visit is off');
      case null:
        return '';
    }
  }

  static String _hm(int h, int m) =>
      '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Fills the form with the current schedule and returns the edit screen to open.
  String beginEdit() {
    _clearSetupDrafts();
    switch (p.regimen) {
      case Regimen.injection:
        if (p.nextInjection != null) drafts['nextInj'] = _ymd(p.nextInjection!);
        drafts['remindVisit'] = p.remindVisit ? '1' : '0';
        return R.editInjection;
      case Regimen.event211:
        drafts['pills'] = '${p.pillsLeft}';
        drafts['testReminder'] = p.testReminder ? '1' : '0';
        return R.editEvent;
      case Regimen.daily:
      case null:
        drafts['time'] = _hm(p.doseHour, p.doseMinute);
        drafts['pills'] = '${p.pillsLeft}';
        drafts['nickname'] = p.pillNickname;
        if (p.pillColor != null) drafts['color'] = p.pillColor!;
        if (p.pillShape != null) drafts['shape'] = p.pillShape!;
        return R.editPill;
    }
  }

  String? editPillError() => dailyError();
  String? editInjectionError() =>
      SetupValidator.nextVisit(drafts['nextInj'], now);
  String? editEventError() => SetupValidator.pills(drafts['pills']);

  /// Saves the edit form as one event. Past slots that are already late are
  /// closed first, so changing the time can never hide a missed dose.
  void saveEdit() {
    _closeMissedSlots();
    switch (p.regimen) {
      case Regimen.injection:
        final next = SetupValidator.parseDate(drafts['nextInj']);
        _emit(
          EventType.scheduleEdited,
          payload: {
            if (next != null)
              'nextInjection': DateTime(
                next.year,
                next.month,
                next.day,
              ).toIso8601String(),
            'remindVisit': drafts['remindVisit'] != '0',
          },
        );
      case Regimen.event211:
        _emit(
          EventType.scheduleEdited,
          payload: {
            'pills':
                int.tryParse((drafts['pills'] ?? '').trim()) ?? p.pillsLeft,
            'testReminder': drafts['testReminder'] != '0',
          },
        );
      case Regimen.daily:
      case null:
        final t =
            SetupValidator.parseHm(drafts['time']) ??
            (p.doseHour, p.doseMinute);
        _emit(
          EventType.scheduleEdited,
          payload: {
            'hour': t.$1,
            'minute': t.$2,
            'pills':
                int.tryParse((drafts['pills'] ?? '').trim()) ?? p.pillsLeft,
            'nickname': (drafts['nickname'] ?? '').trim(),
            'color': drafts['color'],
            'shape': drafts['shape'],
          },
        );
    }
    _clearSetupDrafts();
  }

  /// Asks the phone for permission to show reminders. Call it after the person
  /// has read what the reminders will say (the set-up screen does). The answer
  /// is saved as a setting so Home can mention it if reminders are off.
  Future<bool> requestReminderPermission() async {
    if (prototype) return false;
    final ok = await reminders.requestPermission();
    setSetting('notifPermission', ok);
    return ok;
  }

  // ---- hiding the app -------------------------------------------------------------

  /// On unless the person turned it off.
  bool get hideOnLeave => p.settings['hideOnLeave'] != false;

  /// Tells the phone only when the value changes.
  void _syncPrivacy() {
    final want = hideOnLeave;
    if (_secureSent == want) return;
    _secureSent = want;
    _persist(() => privacy.setSecure(want));
  }

  /// Keeps the window out of screenshots while a secret is on screen (the backup key), even if
  /// the person switched "Hide the app" off. [on] false goes back to their own setting.
  void holdScreenSecure(bool on) {
    final want = on ? true : hideOnLeave;
    _secureSent = want;
    _persist(() => privacy.setSecure(want));
  }

  // ---- appearance ---------------------------------------------------------------

  AppearanceMode get appearanceMode => switch (p.settings['themeMode']) {
    'light' => AppearanceMode.light,
    'dark' => AppearanceMode.dark,
    _ => AppearanceMode.system,
  };

  void setAppearanceMode(AppearanceMode mode) =>
      setSetting('themeMode', mode.name);

  // ---- language -----------------------------------------------------------------

  AppLang get lang => p.settings['language'] == 'vi' ? AppLang.vi : AppLang.en;

  /// Saved as a setting, so it comes back on a new phone with the backup.
  void setLanguage(AppLang l) {
    setSetting('language', l.name);
    unawaited(refreshWidget());
  }

  /// First start only: follow the phone's language if nothing was chosen yet.
  void useDeviceLanguage(String languageCode) {
    if (p.settings.containsKey('language')) return;
    if (languageCode == 'vi') setLanguage(AppLang.vi);
  }

  // ---- more pills ---------------------------------------------------------------

  /// Opens the "more pills" form empty.
  String beginAddPills() {
    drafts.remove('addPills');
    return R.addPills;
  }

  String? addPillsError() =>
      SetupValidator.morePills(drafts['addPills'], p.pillsLeft);

  /// Picked up more pills. Adds to the count; a wrong total is fixed in Edit.
  /// Stores how many were added and the new total (the total is for reading the
  /// log; the count itself is rebuilt from "added").
  void addPills() {
    final n = int.tryParse((drafts['addPills'] ?? '').trim());
    if (n == null || addPillsError() != null) return;
    _emit(
      EventType.supplyUpdated,
      payload: {'added': n, 'total': p.pillsLeft + n},
    );
    drafts.remove('addPills');
  }

  /// A clinic or home HIV test was done. Restarts the 3-month reminder clock.
  void logHivTest() => _emit(EventType.hivTestDone);

  // ---- logging an HIV test ---------------------------------------------------------

  String get lastTestText =>
      p.lastTestAt == null ? tr('none logged yet') : _fmtDate(p.lastTestAt!);

  /// When the next test reminder would come, or null when reminders are off.
  DateTime? get nextTestReminder {
    if (!p.testReminder) return null;
    final base = p.lastTestAt ?? p.scheduleStartedAt;
    if (base == null) return null;
    return DateTime(
      base.year,
      base.month,
      base.day + ReminderPlanner(config).testEveryDays,
    );
  }

  String get nextTestReminderText {
    final next = nextTestReminder;
    return next == null ? tr('Not scheduled') : _fmtDate(next);
  }

  /// Opens the form on today, with the reminder switch as it is now.
  String beginLogTest() {
    drafts['testDate'] = _ymd(now);
    drafts['testReminder'] = p.testReminder ? '1' : '0';
    return R.logTest;
  }

  String? logTestError() => SetupValidator.testDate(drafts['testDate'], now);

  /// Saves the test day. The result is never asked for or stored. A test logged
  /// for an earlier day is dated to that day; today's is dated now.
  void saveTest() {
    final d = SetupValidator.parseDate(drafts['testDate']);
    if (d == null || logTestError() != null) return;
    final today = DateTime(now.year, now.month, now.day);
    final at = d == today ? now : DateTime(d.year, d.month, d.day, 12);
    _emit(EventType.hivTestDone, at: at, payload: {'date': _ymd(d)});
    final wantsReminder = drafts['testReminder'] != '0';
    if (p.regimen != null && wantsReminder != p.testReminder) {
      _emit(EventType.scheduleEdited, payload: {'testReminder': wantsReminder});
    }
    _clearSetupDrafts();
  }

  /// What to tell the person after saving.
  String get testSavedMessage {
    final n = nextTestReminder;
    return n == null
        ? tr('Saved')
        : tr('Saved. Next reminder around {d}.', {'d': _fmtDate(n)});
  }

  void setConsent(String scope, bool value) {
    _emit(EventType.consentChanged, payload: {'scope': scope, 'value': value});
    // Withdrawing from the Advisor is also told to the server, best effort: the phone stops
    // sending at once either way, because the check is on the phone's own record.
    if (scope == 'advisor' && !value) {
      final sess = session;
      if (sess != null) {
        unawaited(() async {
          try {
            await sess.setConsent(false);
          } catch (_) {}
        }());
      }
    }
  }

  // ---- Advisor sign-in ------------------------------------------------------------

  /// The sign-in choices on this phone for the Advisor (Google; Apple too on iPhones).
  List<IdentityKind> get advisorSignInChoices =>
      session?.available ?? const <IdentityKind>[];

  /// True when no sign-in is needed (the prototype) or a valid session is held.
  Future<bool> advisorSignedIn() async =>
      session == null || await session!.signedIn;

  /// The first screen's required sign-in. Order: sign in for the Advisor session (no consent is
  /// recorded), look for a backup when available, then either offer restore or start a new
  /// account. Nothing is recorded when sign-in or backup lookup fails.
  Future<StartResult> signInAtStart(IdentityKind kind) async {
    final sess = session;
    if (sess == null || !sess.available.contains(kind)) {
      return StartResult(
        StartChoice.failed,
        message: tr('Sign-in is not available in this build.'),
      );
    }
    try {
      await sess.signIn(kind);
    } on SessionException catch (e) {
      return StartResult(
        StartChoice.failed,
        message: _sessionMessage(e.problem),
      );
    }
    final pk = kind == IdentityKind.google
        ? BackupProviderKind.drive
        : BackupProviderKind.icloud;
    final b = backup;
    if (b == null || !backupChoices.contains(pk)) {
      register();
      return const StartResult(StartChoice.done);
    }
    switch (await b.find(pk)) {
      case BackupLookup.found:
        return StartResult(StartChoice.restore, kind: pk);
      case BackupLookup.authNeeded:
        return StartResult(
          StartChoice.failed,
          message: tr(
            'Gaâmtachi was not allowed to use your cloud storage. Try again and allow it.',
          ),
        );
      case BackupLookup.offline:
        return StartResult(
          StartChoice.failed,
          message: tr(
            'Could not check your cloud storage for a backup. Check your connection and try again.',
          ),
        );
      case BackupLookup.none:
        register(); // the start is logged first, so the first upload carries it
        final m = await enableBackup(pk);
        return StartResult(StartChoice.done, message: m);
    }
  }

  /// "Agree and continue": signs in when needed, records consent on the server, then on the
  /// phone. Returns null on success, else the message to show; nothing is recorded on failure.
  Future<String?> agreeToAdvisor([IdentityKind? kind]) async {
    final sess = session;
    if (sess != null) {
      try {
        if (!await sess.signedIn) {
          final k =
              kind ?? (sess.available.isNotEmpty ? sess.available.first : null);
          if (k == null) return tr('Sign-in is not available in this build.');
          await sess.signIn(k);
        }
        await sess.setConsent(true);
      } on SessionException catch (e) {
        return _sessionMessage(e.problem);
      }
    }
    setConsent('advisor', true);
    return null;
  }

  /// "Delete my Advisor data": asks the server to erase the consent record and monthly counts,
  /// then withdraws consent on the phone. Returns a message on failure; the phone-side consent
  /// is then left as it was.
  Future<String?> deleteAdvisorData() async {
    final sess = session;
    if (sess != null) {
      try {
        if (!await sess.signedIn) {
          return tr('Sign in again to delete your Advisor data.');
        }
        await sess.deleteData();
      } on SessionException catch (e) {
        return _sessionMessage(e.problem);
      }
    }
    if (advisorConsented) setConsent('advisor', false);
    return null;
  }

  String _sessionMessage(SessionProblem p) {
    switch (p) {
      case SessionProblem.cancelled:
        return tr('Sign-in was cancelled. Nothing was changed.');
      case SessionProblem.offline:
        return tr(
          'Could not reach the Advisor. Try again when you are online.',
        );
      case SessionProblem.rejected:
        return tr('Sign-in did not work. Please try again.');
      case SessionProblem.rateLimited:
        return tr('Too many tries. Please wait a little and try again.');
      case SessionProblem.server:
        return tr(
          'The Advisor is not working right now. Please try again later.',
        );
    }
  }

  /// "Check on me tomorrow": when the one gentle message will come, or null. It is the
  /// day after the switch was turned on, at [checkInHour]. Kept as the switch event
  /// only (no reason, no text), so it follows the log like everything else.
  static const int checkInHour = 10;

  DateTime? get checkInAt {
    if (p.settings['checkIn'] != true) return null;
    for (var i = _log.length - 1; i >= 0; i--) {
      final e = _log[i];
      if (e.type == EventType.settingChanged &&
          e.get<String>('key') == 'checkIn') {
        final t = e.occurredAt;
        return DateTime(t.year, t.month, t.day + 1, checkInHour);
      }
    }
    return null;
  }

  void setSetting(String key, Object? value) =>
      _emit(EventType.settingChanged, payload: {'key': key, 'value': value});

  void toggleOnline(bool v) {
    online = v;
    notifyListeners();
  }

  /// Deletes local data too. (Server-side deletion goes through the backend.)
  String deleteAccount() {
    _log.clear();
    _persist(repo.clear);
    final b = backup;
    if (b != null) {
      _persist(
        b.deleteBackup,
      ); // the cloud copy too; retried by the user if offline
    }
    final sess = session;
    if (sess != null) {
      // Erase what the Advisor server holds, best effort: needs a live session and a connection.
      _persist(() async {
        try {
          await sess.deleteData();
        } catch (_) {}
      });
    }
    petChat.clear();
    aiChat.clear();
    _rebuild();
    _syncReminders();
    _syncBackground();
    notifyListeners();
    return R.main;
  }

  /// Gaâmtachi chat. Returns the help route on a red-flag hit, else [kStay].
  /// A low-mood message gets a warm line first, then the normal answer.
  String sendPet(String text, {InputMode input = InputMode.text}) {
    final t = text.trim();
    if (t.isEmpty) return kStay;
    petChat.add(ChatMessage('me', t));
    final spoken = t == _voiceTop;
    final candidates = _safetyCandidates(t);
    final hit = safety.check(candidates);
    _forgetVoice();
    _emit(
      EventType.chatSent,
      input: spoken ? InputMode.voice : input,
      payload: _chatPayload('pet', t, hit),
    );
    final petGeneration = _petResourceGeneration;
    if (hit.level != SafetyLevel.helpCard) {
      unawaited(_secondLook(candidates, petGeneration: petGeneration));
    }
    if (hit.level == SafetyLevel.helpCard) {
      _aimHelp(hit);
      petChat.add(
        const ChatMessage(
          'pet',
          'Oh no, are you okay? Let\'s find the right help.',
        ),
      );
      notifyListeners();
      return R.help;
    }
    if (hit.level == SafetyLevel.sympathy) {
      petChat.add(
        const ChatMessage(
          'pet',
          'That sounds heavy. I\'m here, and you don\'t have to rush. If you want to talk to someone, tap Help any time.',
        ),
      );
    }
    final engine = llm;
    if (engine != null && engine.isLoaded) {
      _petActiveGenerations++;
      petPendingAnswer = _askPetEdge(t, _petResourceGeneration, engine, rag);
    } else {
      final a = pet.answer(t);
      petChat.add(ChatMessage('pet', a.text));
      notifyListeners();
    }
    return kStay;
  }

  /// Pending async generation for on-device edge AI pet chat.
  Future<void>? petPendingAnswer;

  /// On-device Edge AI cascade for Gaâmtachi companion chat.
  Future<void> _askPetEdge(
    String text,
    int generation,
    LocalLlmEngine engine,
    RagKnowledgeService? knowledge,
  ) async {
    var pendingMessage = const ChatMessage('pet', 'Thinking…');
    _petPendingMessages.add(pendingMessage);
    petChat.add(pendingMessage);
    notifyListeners();
    final slot = petChat.length - 1;
    String reply;
    try {
      final q = const AdvisorRedactor().redact(text, known: _knownNames);
      final summary = {
        'streak': p.streak,
        'regimen': p.regimen?.name,
        'language': L10n.lang.name,
      };
      final gateway = EdgeAdvisorGateway(
        llm: engine,
        rag: knowledge,
        redactor: const AdvisorRedactor(),
      );
      final r = await gateway.askWithProgress(
        question: q.text,
        summary: summary,
        onStage: (stage) {
          if (generation != _petResourceGeneration) return;
          final label = _petStages[stage];
          if (label == null) return;
          _petPendingMessages.remove(pendingMessage);
          pendingMessage = ChatMessage('pet', label);
          _petPendingMessages.add(pendingMessage);
          petChat[slot] = pendingMessage;
          notifyListeners();
        },
      );
      reply = r.citation.isNotEmpty ? '${r.text} · ${r.citation}' : r.text;
    } on AdvisorUnavailable catch (e) {
      reply = _advisorMessage(e.reason);
    } catch (_) {
      final a = pet.answer(text);
      reply = a.text;
    }
    if (generation != _petResourceGeneration) return;
    _petPendingMessages.remove(pendingMessage);
    petChat[slot] = ChatMessage('pet', reply);
    _petActiveGenerations--;
    if (_petActiveGenerations == 0) petPendingAnswer = null;
    notifyListeners();
  }

  /// The second net, run after Gaâmtachi has already answered. A hit adds one careful line and
  /// aims the Help card at the topic; it never takes the answer back.
  Future<void> _secondLook(
    List<String> candidates, {
    required int petGeneration,
  }) async {
    final hit = await semantic.look(candidates);
    if (petGeneration != _petResourceGeneration) return;
    if (hit.level != SafetyLevel.helpCard) return;
    _aimHelp(hit);
    petChat.add(
      const ChatMessage(
        'pet',
        'I may have missed something important. If you are in danger or feel unwell, tap Help and I will show you who to call.',
      ),
    );
    notifyListeners();
  }

  /// What an event may say about a chat message: the length, which channel,
  /// and which rule fired. Never the text itself.
  Map<String, Object?> _chatPayload(
    String channel,
    String text,
    SafetyResult hit,
  ) => {
    'channel': channel,
    'length': text.length,
    'flag': hit.level.name,
    if (hit.ruleId != null) 'rule': hit.ruleId,
    if (hit.category != null) 'category': hit.category,
  };

  // ---- history and settings in force --------------------------------------------

  List<HistoryItem> get testHistory => History.tests(_log);
  List<HistoryItem> get pickupHistory => History.pickups(_log);

  /// Takes back a mistaken HIV test or pill pickup. The entry stays in the log (the log
  /// is never edited) and a removal event points at it. To fix an entry, remove it and
  /// log the right one. Returns false when there is nothing to take back.
  bool removeEntry(String id) {
    final matches = _log.where((e) => e.id == id);
    if (matches.isEmpty || !isRemovable(matches.first)) return false;
    if (removedIds(_log).contains(id)) return false;
    _emit(EventType.entryRemoved, replaces: id);
    return true;
  }

  /// The pill count there would be if this entry were taken back, so the screen can
  /// say what will change before the person confirms.
  int pillsAfterRemoving(String id) {
    final without = Projection.replay(
      _log.followedBy([
        AppEvent(
          id: '~preview',
          type: EventType.entryRemoved,
          tag: EventTag.clinical,
          occurredAt: now,
          recordedAt: now,
          replaces: id,
        ),
      ]),
      engine: engine,
      game: game,
      timeline: timeline,
    );
    return without.pillsLeft;
  }

  ConfigInfo get configInfo => ConfigInfo.of(timeline, now);

  /// "Oct 23, 2026" or "23 thg 10, 2026".
  String formatDateY(DateTime d) => '${_fmtDate(d)}, ${d.year}';

  /// Public version of the short date used in messages.
  String formatDate(DateTime d) => _fmtDate(d);

  // ---- AI Advisor -----------------------------------------------------------------

  /// True right after a real answer, until the person rates it or asks again.
  bool advisorCanRate = false;

  AdvisorUsage? _advisorUsage;
  String? _advisorUsageMonth;

  /// True right after a rating, so the screen can say thanks.
  bool advisorThanks = false;

  /// "That helped" or "Not helpful". Keeps only the yes or no.
  void rateAdvisor(bool helped) {
    if (!advisorCanRate) return;
    advisorCanRate = false;
    advisorThanks = true;
    _emit(EventType.adviceRated, payload: {'helped': helped});
  }

  int get advisorRated =>
      _log.where((e) => e.type == EventType.adviceRated).length;
  int get advisorHelped => _log
      .where(
        (e) => e.type == EventType.adviceRated && e.get<bool>('helped') == true,
      )
      .length;

  AdvisorUsage? get _currentAdvisorUsage =>
      _advisorUsageMonth == Projection.month(now) ? _advisorUsage : null;

  int get advisorQuestionsTotal =>
      _currentAdvisorUsage?.total ?? advisorMonthlyLimit;

  /// Uses the server's counter after a cloud answer; otherwise shows a local estimate.
  int get advisorQuestionsLeft {
    final serverUsage = _currentAdvisorUsage;
    if (serverUsage != null) return serverUsage.remaining;
    final month = Projection.month(now);
    final used = _log.where(
      (e) =>
          e.type == EventType.chatSent &&
          e.get<String>('channel') == 'ai' &&
          e.get<bool>('sent') == true &&
          Projection.month(e.occurredAt) == month,
    );
    final left = advisorMonthlyLimit - used.length;
    return left < 0 ? 0 : left;
  }

  bool advisorBusy = false;
  int _advisorRequestSequence = 0;
  int? _activeAdvisorRequestId;
  AdvisorRequestCancellation? _activeAdvisorCancellation;
  ChatMessage? _advisorTemporaryMessage;

  bool get advisorCanCancel =>
      advisorBusy &&
      _activeAdvisorCancellation != null &&
      !_activeAdvisorCancellation!.isAborted;

  void cancelAdvisor() {
    final cancellation = _activeAdvisorCancellation;
    if (!advisorCanCancel || cancellation == null) return;
    cancellation.cancel();
    final slot = _advisorTemporaryMessageIndex();
    if (slot >= 0) {
      aiChat.removeAt(slot);
    }
    _advisorTemporaryMessage = null;
    notifyListeners();
  }

  int _advisorTemporaryMessageIndex() {
    final temporary = _advisorTemporaryMessage;
    return temporary == null
        ? -1
        : aiChat.indexWhere((message) => identical(message, temporary));
  }

  /// Names the app already knows, removed from a question before it is sent.
  List<String> get _knownNames => [
    p.alias,
    p.pillNickname,
    for (final c in directory.clinics) c.name,
  ];

  /// AI Advisor chat. Crisis routing stays with the gateway; other safety checks stay local.
  /// Sent questions are redacted and paired with a small summary, never the dose log or journal.
  Future<String> sendAdvisor(String text) async {
    final t = text.trim();
    if (t.isEmpty || advisorBusy) return kStay;
    final spoken = t == _voiceTop;
    final candidates = _safetyCandidates(t);
    final gateway = advisor;
    var hit = safety.check(candidates);
    if (hit.category == 'crisis') hit = SafetyResult.none;
    _forgetVoice();
    advisorCanRate = false;
    advisorThanks = false;
    // The semantic second look may only add non-crisis local Help results for Advisor questions.
    if (hit.level != SafetyLevel.helpCard) {
      final second = await semantic.look(candidates);
      if (second.level == SafetyLevel.helpCard && second.category != 'crisis') {
        hit = second;
      }
    }
    if (hit.level == SafetyLevel.helpCard) {
      _aimHelp(hit);
      aiChat.add(ChatMessage('me', t));
      aiChat.add(
        const ChatMessage(
          'ai',
          'This matters more than an answer from me. Let\'s find the right help.',
        ),
      );
      _emit(
        EventType.chatSent,
        input: spoken ? InputMode.voice : InputMode.text,
        payload: _chatPayload('ai', t, hit),
      );
      return R.help;
    }
    if (!advisorUsable) {
      aiChat.add(
        ChatMessage(
          'ai',
          !advisorConsented ? 'Please agree first.' : 'Needs internet.',
        ),
      );
      notifyListeners();
      return kStay;
    }
    aiChat.add(ChatMessage('me', t));
    final requestId = ++_advisorRequestSequence;
    final cancellation = gateway is CancellableAdvisorGateway
        ? AdvisorRequestCancellation()
        : null;
    _activeAdvisorRequestId = requestId;
    _activeAdvisorCancellation = cancellation;
    advisorBusy = true;
    _advisorTemporaryMessage = ChatMessage('ai', 'Thinking…');
    aiChat.add(_advisorTemporaryMessage!);
    notifyListeners();
    late String reply;
    var sent = false;
    var answered = false;
    var wasCancelled = false;
    String? navigationRoute;
    try {
      final q = const AdvisorRedactor().redact(t, known: _knownNames);
      final summary = {
        'streak': p.streak,
        'regimen': p.regimen?.name,
        'language': L10n.lang.name,
      };
      final r = gateway is CancellableAdvisorGateway
          ? await gateway.askCancellable(
              question: q.text,
              summary: summary,
              cancellation: cancellation!,
            )
          : await gateway.ask(question: q.text, summary: summary);
      if (cancellation?.isUserCancelled == true) {
        wasCancelled = true;
        return kStay;
      }
      sent = r.route == 'answer';
      if (sent) {
        _advisorUsage = r.usage;
        _advisorUsageMonth = r.usage == null ? null : Projection.month(now);
      }
      switch (r.route) {
        case 'template':
          reply = tr('AI: {text}', {'text': r.text});
          break;
        case 'help':
          _aimHelp(
            SafetyResult(SafetyLevel.helpCard, category: r.topic ?? 'crisis'),
          );
          reply = tr(
            'This matters more than an answer from me. Let\'s find the right help.',
          );
          navigationRoute = R.help;
          break;
        case 'faq':
          reply = tr('Opening the app guide.');
          navigationRoute = R.ask;
          break;
        default:
          reply = tr('AI: {text} · Source: {source}', {
            'text': r.text,
            'source': r.citation,
          });
          answered = true;
          break;
      }
    } on AdvisorRequestCancelled {
      wasCancelled = true;
      return kStay;
    } on AdvisorUnavailable catch (e) {
      if (cancellation?.isUserCancelled == true) {
        wasCancelled = true;
        return kStay;
      }
      reply = _advisorMessage(e.reason);
      sent =
          e.reason == 'badAnswer'; // it reached the server and used a question
      if (sent) {
        _advisorUsage = null;
        _advisorUsageMonth = null;
      }
    } catch (_) {
      if (cancellation?.isUserCancelled == true) {
        wasCancelled = true;
        return kStay;
      }
      reply = _advisorMessage('server');
    } finally {
      if (_activeAdvisorRequestId == requestId) {
        advisorBusy = false;
        final cancelled = wasCancelled || cancellation?.isUserCancelled == true;
        if (cancelled) {
          final currentSlot = _advisorTemporaryMessageIndex();
          if (currentSlot >= 0) {
            aiChat.removeAt(currentSlot);
          }
        } else {
          final currentSlot = _advisorTemporaryMessageIndex();
          if (currentSlot >= 0) aiChat[currentSlot] = ChatMessage('ai', reply);
          advisorCanRate = answered;
          _emit(
            EventType.chatSent,
            input: spoken ? InputMode.voice : InputMode.text,
            payload: {..._chatPayload('ai', t, hit), 'sent': sent},
          );
        }
        _advisorTemporaryMessage = null;
        _activeAdvisorRequestId = null;
        _activeAdvisorCancellation = null;
        notifyListeners();
      }
    }
    return navigationRoute ?? kStay;
  }

  /// Local Pet Chat model stages; the cloud Advisor uses a client-side loading animation.
  static const _petStages = {
    'understanding': 'Understanding your question…',
    'searching': 'Looking through the guidelines…',
    'ranking': 'Choosing the best sources…',
    'writing': 'Writing an answer…',
    'checking': 'Double-checking the answer…',
  };

  static String _advisorMessage(String reason) {
    switch (reason) {
      case 'offline':
        return 'I could not reach the Advisor. Please try again when you are online.';
      case 'capReached':
        return 'The Advisor has reached its limit for now. Gaâmtachi can still answer common questions, and a clinic can help with the rest.';
      case 'noConsent':
        return 'Please agree first.';
      case 'signIn':
        return 'Please sign in again to use the Advisor. You can do it under AI Advisor in Settings.';
      case 'rejected':
        return 'The Advisor could not take that question. You could say it another way, or ask your clinic.';
      case 'badAnswer':
        return 'I could not give a safe answer to that. Please ask your clinic.';
      default:
        return 'The Advisor is not working right now. Please try again later, or ask your clinic.';
    }
  }

  // ---- internals ---------------------------------------------------------------

  AppEvent _emit(
    EventType type, {
    Map<String, Object?> payload = const <String, Object?>{},
    InputMode input = InputMode.tap,
    DateTime? at,
    String? replaces,
    bool notify = true,
  }) {
    final t = at ?? now;
    final e = AppEvent(
      id: '${t.microsecondsSinceEpoch.toRadixString(36)}-${(_idCounter++).toRadixString(36)}',
      type: type,
      tag: defaultTag(type),
      occurredAt: t,
      recordedAt: now,
      input: input,
      payload: payload,
      replaces: replaces,
    );
    _log.add(e);
    _persist(() => repo.append(e));
    if (notify) {
      _rebuild();
      _syncReminders();
      _syncBackground();
      _scheduleBackup();
      notifyListeners();
    }
    return e;
  }

  void _rebuild() {
    p = Projection.replay(_log, engine: engine, game: game, timeline: timeline);
    L10n.lang = lang;
    L10n.petName = petName;
    _syncPrivacy();
  }

  /// Any slot past the moderate window with no log becomes a missed slot.
  void _closeMissedSlots() {
    if (p.scheduleStatus != ScheduleStatus.active ||
        p.regimen != Regimen.daily) {
      return;
    }
    var due = currentDue;
    final since = p.lastPresenceAt;
    for (var i = 0; i < 14; i++) {
      final counted =
          (since == null || due.isAfter(since)) &&
          (p.slotsFrom == null || due.isAfter(p.slotsFrom!));
      if (counted &&
          engine.isMissed(due, now) &&
          !p.loggedSlots.contains(Projection.day(due)) &&
          !p.missedSlots.contains(Projection.day(due))) {
        _emit(
          EventType.slotMissed,
          payload: {'due': due.toIso8601String()},
          at: due.add(config.moderateMax).add(const Duration(minutes: 1)),
          notify: false,
        );
        _rebuild();
      }
      due = due.subtract(const Duration(days: 1));
    }
  }

  /// Demo history: 49 days of on-time doses with one missed day 13 days ago,
  /// so the demo shows 12 day streak, 48 days together, 9 pills left.
  void _seed() {
    var id = 0;
    void add(EventType t, DateTime at, Map<String, Object?> payload) {
      _log.add(
        AppEvent(
          id: 'seed-${(id++).toRadixString(36)}',
          type: t,
          tag: defaultTag(t),
          occurredAt: at,
          recordedAt: at,
          payload: payload,
        ),
      );
    }

    final start = DateTime(
      _base.year,
      _base.month,
      _base.day,
    ).subtract(const Duration(days: 49));
    add(EventType.accountCreated, start, {'alias': 'friend'});
    add(EventType.consentChanged, start, {'scope': 'backup', 'value': true});
    add(EventType.scheduleStarted, start, {
      'regimen': Regimen.daily.name,
      'hour': 20,
      'minute': 0,
      'pills': 57,
      'nickname': 'my blue one',
    });
    for (var d = 49; d >= 1; d--) {
      final day = DateTime(
        _base.year,
        _base.month,
        _base.day,
      ).subtract(Duration(days: d));
      final due = DateTime(day.year, day.month, day.day, 20, 0);
      if (d == 13) {
        add(
          EventType.slotMissed,
          due.add(const Duration(hours: 12, minutes: 1)),
          {'due': due.toIso8601String()},
        );
      } else {
        add(EventType.doseTaken, due.add(const Duration(minutes: 2)), {
          'due': due.toIso8601String(),
        });
      }
    }
    // Past milestone gifts already opened.
    final last = DateTime(
      _base.year,
      _base.month,
      _base.day,
    ).subtract(const Duration(days: 1, hours: -20));
    for (final d in [7, 14, 30]) {
      add(EventType.giftOpened, last, {'days': d});
    }
    add(EventType.consentChanged, last, {'scope': 'advisor', 'value': false});
  }

  static String _fmt12(int h, int m) {
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh:${m.toString().padLeft(2, '0')} ${h >= 12 ? 'pm' : 'am'}';
  }

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  static String _fmtDate(DateTime d) => L10n.isVi
      ? '${d.day} thg ${d.month}'
      : '${_months[d.month - 1]} ${d.day}';
}
