import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../store/app_store.dart';
import '../ui/home_router.dart';
import '../ui/my_prep_router.dart';
import '../ui/kit.dart';
import 'routes.dart';
import 'navigation_coordinator.dart';
import 'theme.dart';
import '../ui/screens/onboarding_setup.dart';
import '../ui/screens/home_states.dart';
import '../ui/screens/dose_flow.dart';
import '../ui/screens/schedule.dart';
import '../ui/screens/mission.dart';
import '../ui/screens/help_safety.dart';
import '../ui/screens/chat.dart';
import '../ui/screens/bong.dart';
import '../ui/screens/settings.dart';

class GaamtachiApp extends StatefulWidget {
  const GaamtachiApp({
    super.key,
    this.store,
    this.initialRoute = R.main,
    this.webFrame,
  });
  final AppStore? store;
  final String initialRoute;
  final bool? webFrame;

  @override
  State<GaamtachiApp> createState() => _GaamtachiAppState();
}

class _GaamtachiAppState extends State<GaamtachiApp>
    with WidgetsBindingObserver {
  late final AppStore _store = widget.store ?? AppStore();
  late final NavigationCoordinator _navigationCoordinator =
      NavigationCoordinator(_store);
  AppLang _lang = L10n.lang;
  late AppearanceMode _appearance;
  bool _covered = false; // app not in front and the person asked to hide it
  bool _locked = false; // the PIN screen is up
  bool _petOnly = false; // only the pet is showing
  final GlobalKey<NavigatorState> _nav = GlobalKey<NavigatorState>();

  void _onStore() {
    final lang = L10n.lang;
    final appearance = _store.appearanceMode;
    final locked = _store.locked;
    final petOnly = _store.petOnly;
    if (locked != _locked || petOnly != _petOnly) {
      FocusManager.instance.primaryFocus
          ?.unfocus(); // no keyboard left open under the lock
    }
    if (lang != _lang ||
        appearance != _appearance ||
        locked != _locked ||
        petOnly != _petOnly) {
      setState(() {
        _lang = lang;
        _appearance = appearance;
        _locked = locked;
        _petOnly = petOnly;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _appearance = _store.appearanceMode;
    WidgetsBinding.instance.addObserver(this);
    _store.addListener(_onStore);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _store.onBackInApp();
      _store.onClockTick();
      _store.refreshWidget();
    } else {
      _store.onLeftApp();
    }
    if (state == AppLifecycleState.paused) {
      _store.flush();
      _store.cancelListening(); // the mic is never open in the background
    }
    final away = state != AppLifecycleState.resumed && _store.hideOnLeave;
    if (away != _covered) setState(() => _covered = away);
  }

  @override
  void didChangeMetrics() => _store.onClockTick();

  @override
  void dispose() {
    _store.removeListener(_onStore);
    WidgetsBinding.instance.removeObserver(this);
    if (widget.store == null) _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return StoreScope(
      store: _store,
      child: MaterialApp(
        title: 'Gaâmtachi',
        debugShowCheckedModeBanner: false,
        navigatorKey: _nav,
        navigatorObservers: [_navigationCoordinator],
        locale: Locale(_lang.name),
        supportedLocales: const [Locale('en'), Locale('vi')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(dark: false),
        darkTheme: buildTheme(dark: true),
        themeMode: switch (_appearance) {
          AppearanceMode.system => ThemeMode.system,
          AppearanceMode.light => ThemeMode.light,
          AppearanceMode.dark => ThemeMode.dark,
        },
        builder: (context, child) => NavigationCoordinatorScope(
          coordinator: _navigationCoordinator,
          child: WWebFrame(
            enabled: widget.webFrame ?? kIsWeb,
            child: Stack(
              textDirection: TextDirection.ltr,
              children: [
                Positioned.fill(
                  child: LangScope(
                    lang: _lang,
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
                if (_petOnly && !_locked)
                  Positioned.fill(
                    child: LangScope(lang: _lang, child: const WPetOnlyRoom()),
                  ),
                if (_locked)
                  Positioned.fill(
                    child: LangScope(
                      lang: _lang,
                      child: WLockScreen(
                        onErased: () => _nav.currentState
                            ?.pushNamedAndRemoveUntil(R.main, (_) => false),
                      ),
                    ),
                  ),
                if (_covered) const Positioned.fill(child: WPrivacyCover()),
              ],
            ),
          ),
        ),
        initialRoute: widget.initialRoute,
        routes: {
          R.login: (_) => const MainScreen(),
          R.home: (_) => const HomeRouterScreen(),
          R.main: (_) => const MainScreen(),
          R.companion: (_) => const CompanionScreen(),
          R.restore: (_) => const RestoreScreen(),
          R.intro1: (_) => const Intro1Screen(),
          R.intro2: (_) => const Intro2Screen(),
          R.intro3: (_) => const Intro3Screen(),
          R.homeNew: (_) => const HomeNewScreen(),
          R.setupRegimen: (_) => const SetupRegimenScreen(),
          R.setupPill: (_) => const SetupPillScreen(),
          R.setupInjection: (_) => const SetupInjectionScreen(),
          R.setupEventDriven: (_) => const SetupEventDrivenScreen(),
          R.waiting: (_) => const WaitingScreen(),
          R.homeMissed: (_) => const HomeMissedScreen(),
          R.homeAway: (_) => const HomeAwayScreen(),
          R.homePaused: (_) => const HomePausedScreen(),
          R.homeInjection: (_) => const HomeInjectionScreen(),
          R.homeEvent: (_) => const HomeEventScreen(),
          R.taken: (_) => const TakenScreen(),
          R.takenLate: (_) => const TakenLateScreen(),
          R.skip: (_) => const SkipScreen(),
          R.checkin: (_) => const CheckinScreen(),
          R.myPrEP: (_) => const MyPrEPRouterScreen(),
          R.editPill: (_) => const EditPillScreen(),
          R.editInjection: (_) => const EditInjectionScreen(),
          R.addPills: (_) => const AddPillsScreen(),
          R.logTest: (_) => const LogTestScreen(),
          R.editEvent: (_) => const EditEventScreen(),
          R.pauseConfirm: (_) => const PauseConfirmScreen(),
          R.myPrEPPaused: (_) => const MyPrEPPausedScreen(),
          R.stopConfirm: (_) => const StopConfirmScreen(),
          R.resumeConfirm: (_) => const ResumeConfirmScreen(),
          R.planStart: (_) => const PlanStartScreen(),
          R.mission: (_) => const MissionScreen(),
          R.logExposure: (_) => const LogExposureScreen(),
          R.missionLate: (_) => const MissionLateScreen(),
          R.missionOffPlan: (_) => const MissionOffPlanScreen(),
          R.missionComplete: (_) => const MissionCompleteScreen(),
          R.help: (_) => const HelpScreen(),
          R.clinicList: (_) => const ClinicListScreen(),
          R.pinSettings: (_) => const PinSettingsScreen(),
          R.ask: (_) => const AskScreen(),
          R.askListening: (_) => const AskListeningScreen(),
          R.askOffline: (_) => const AskOfflineScreen(),
          R.advisorConsent: (_) => const AdvisorConsentScreen(),
          R.advisorChat: (_) => const AdvisorChatScreen(),
          R.advisorOffline: (_) => const AdvisorOfflineScreen(),
          R.petRoom: (_) => const PetRoomScreen(),
          R.shop: (_) => const ShopScreen(),
          R.rewards: (_) => const RewardsScreen(),
          R.earnCoins: (_) => const EarnCoinsScreen(),
          R.journey: (_) => const JourneyScreen(),
          R.milestone: (_) => const MilestoneScreen(),
          R.learnCard: (_) => const LearnCardScreen(),
          R.miniGame: (_) => const MiniGameScreen(),
          R.settings: (_) => const SettingsScreen(),
          R.companionSettings: (_) => const CompanionSettingsScreen(),
          R.myData: (_) => const MyDataScreen(),
          R.privacy: (_) => const PrivacyScreen(),
          R.consentHistory: (_) => const ConsentHistoryScreen(),
          R.petMemory: (_) => const PetMemoryScreen(),
          R.advisorMemory: (_) => const AdvisorMemoryScreen(),
          R.performance: (_) => const PerformanceScreen(),
          R.devices: (_) => const DevicesScreen(),
          R.backup: (_) => const BackupScreen(),
          R.backupKey: (_) => const BackupKeyScreen(),
          R.petTone: (_) => const PetToneScreen(),
          R.logOut: (_) => const LogOutScreen(),
          R.language: (_) => const LanguageScreen(),
          R.appearance: (_) => const AppearanceScreen(),
          R.deleteAccount: (_) => const DeleteAccountScreen(),
        },
      ),
    );
  }
}
