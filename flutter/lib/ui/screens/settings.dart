// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../../models/device_profile.dart';
import '../kit.dart';

/// Settings
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Settings',
      back: false,
      nav: 3,
      children: [
        WH('Settings'),
        WS('My PrEP'),
        WRow('My schedule', to: R.myPrEP),
        WRow('My history and settings', to: R.myData),
        WRow('How Gaâmtachi works', to: R.intro1),
        WS('Privacy'),
        WRow('Privacy and reminders', to: R.privacy),
        WRow('Consent history', to: R.consentHistory),
        WS('Your pet'),
        WRow('Change animal or name', to: R.companionSettings),
        WRow('How firm should Gaâmtachi be?', to: R.petTone),
        WRow('What Gaâmtachi remembers', to: R.petMemory),
        WS('AI'),
        WRow('AI Advisor', sub: 'Off by default', to: R.advisorConsent),
        WRow('What the Advisor remembers', to: R.advisorMemory),
        WRow('Phone performance', to: R.performance),
        WS(s.backupAvailable ? 'Account and backup' : 'Account'),
        if (s.backupAvailable) ...[
          WRow(
            'Backup',
            sub: tr('{backupStatus}', {'backupStatus': s.backupStatus}),
            to: R.backup,
          ),
          WRow('My devices', to: R.devices),
        ],
        WRow('Appearance', to: R.appearance),
        WRow('Language', to: R.language),
        WRow('Log out', to: R.logOut),
        WRow('Delete my account and data', to: R.deleteAccount),
      ],
    );
  }
}

/// Your companion (Change the animal or the name)
class CompanionSettingsScreen extends StatelessWidget {
  const CompanionSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Your companion',
      children: [WH('Your companion'), WCompanionPicker(firstRun: false)],
    );
  }
}

/// My history and settings
class MyDataScreen extends StatelessWidget {
  const MyDataScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'My history and settings',
      children: [WH('My history and settings'), WMyData()],
    );
  }
}

/// Privacy and reminders
class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final backupAvailable = StoreScope.of(context).backupAvailable;
    return WScaffold(
      title: 'Privacy and reminders',
      children: [
        WField(
          'Reminder wording',
          hint: 'Time to feed your pet',
          obscure: false,
          lines: 1,
          draft: 'reminderText',
        ),
        WBtn(
          'Save wording',
          to: null,
          act: (c) => StoreScope.of(c).saveReminderText(),
        ),
        WSwitch(
          'Hide the app when I leave it',
          on: true,
          setting: 'hideOnLeave',
        ),
        _HomeWidgetSwitch(),
        if (StoreScope.of(context).widgetEnabled) ...[
          WCard(
            children: [
              WH('Add the widget'),
              WS(
                'iOS: Long-press your home screen → tap + → search "Gaâmtachi" → add widget.\n'
                'Android: Long-press your home screen → Widgets → find "Gaâmtachi" → add to home screen.',
              ),
            ],
          ),
        ],
        WSwitch(
          'Pet sounds and voice',
          on: false,
          sub: 'Off by default',
          setting: 'petSounds',
        ),
        WRow('PIN lock', to: R.pinSettings),
        if (backupAvailable) ...[
          WSwitch('Encrypted backup', on: true, setting: 'backupOn'),
          WRow('Backup', to: R.backup),
        ],
      ],
    );
  }
}

/// Consent history
class ConsentHistoryScreen extends StatelessWidget {
  const ConsentHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Consent history',
      children: [WH('What you agreed to'), WConsentHistory()],
    );
  }
}

/// What Gaâmtachi remembers
class PetMemoryScreen extends StatelessWidget {
  const PetMemoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'What Gaâmtachi remembers',
      children: [
        WH('What Gaâmtachi remembers'),
        WCard(
          children: [
            WP(
              'Gaâmtachi does not keep notes about what you say. What you type to Gaâmtachi is not saved.',
            ),
            WP(
              'Gaâmtachi only knows your days together, your streak and your coins.',
            ),
          ],
        ),
        WNote(
          'Sensitive things are never brought up unless you do.',
          tone: 'info',
        ),
      ],
    );
  }
}

/// What the Advisor remembers
class AdvisorMemoryScreen extends StatelessWidget {
  const AdvisorMemoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'What the Advisor remembers',
      children: [
        WH('What the Advisor remembers'),
        WCard(
          children: [
            WP(
              'The Advisor keeps nothing between questions. Each question is sent on its own, with a short summary: your regimen and streak.',
            ),
            WRow(
              'Questions left this month',
              sub: tr('{advisorQuestionsLeft}', {
                'advisorQuestionsLeft': s.advisorQuestionsLeft,
              }),
            ),
            WRow(
              'Answers you found helpful',
              sub: tr('{advisorHelped} of {advisorRated}', {
                'advisorHelped': s.advisorHelped,
                'advisorRated': s.advisorRated,
              }),
            ),
          ],
        ),
        WNote(
          'Never kept: dose log, journal, name, phone number.',
          tone: 'info',
        ),
        WBtn(
          'Turn off the Advisor',
          to: null,
          act: (c) {
            StoreScope.of(c).setConsent('advisor', false);
            return kStay;
          },
        ),
        WAdvisorDelete(),
      ],
    );
  }
}

/// Phone performance
class PerformanceScreen extends StatelessWidget {
  const PerformanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final hasModel = s.llm != null && s.llm!.isLoaded;

    return WScaffold(
      title: 'Phone performance',
      children: [
        WH('Phone performance'),
        WRadio('Automatic', selected: true, sub: 'Full on this phone'),
        WRadio('Saver', selected: false, sub: 'Written phrases, no generation'),
        WRadio('Minimal', selected: false, sub: 'Reminders and logging only'),
        if (s.deviceProfile.isSupportedForLlm) ...[
          WSwitch(
            'Download models on Wi-Fi only',
            on: true,
            setting: 'wifiOnly',
          ),
          if (hasModel)
            WNote(
              'On-device AI model is loaded (${s.llm!.backendType.name})',
              tone: 'good',
            )
          else if (s.isDownloadingModel)
            WCard(
              children: [
                WS('Downloading language models…'),
                WP('${(s.modelDownloadProgress * 100).toStringAsFixed(0)}%'),
              ],
            )
          else ...[
            WBtn('Set up on-device AI in Gaâmtachi chat', to: R.ask),
            if (s.modelDownloadError != null)
              WNote(s.modelDownloadError!, tone: 'warn'),
          ],
        ],
        WNote('Safety help works in every mode.', tone: 'good'),
      ],
    );
  }
}

/// My devices
class DevicesScreen extends StatelessWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (!s.backupAvailable) {
      return WScaffold(
        title: 'My devices',
        children: [
          WH('My devices'),
          WNote('Cloud backup is unavailable in this build.', tone: 'warn'),
        ],
      );
    }
    return WScaffold(
      title: 'My devices',
      children: [
        WH('My devices'),
        WCard(
          children: [
            WP('This phone'),
            WSwitch('Sends my reminders', on: true, setting: 'remindersHere'),
          ],
        ),
        WS(
          'A new phone can bring your data back with your backup key, from your own cloud storage.',
        ),
      ],
    );
  }
}

/// Backup
class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(title: 'Backup', children: [WH('Backup'), WBackup()]);
  }
}

/// Your backup key
class BackupKeyScreen extends StatelessWidget {
  const BackupKeyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Your backup key',
      children: [WH('Your backup key'), WBackupKey()],
    );
  }
}

/// How firm should Gaâmtachi be?
class PetToneScreen extends StatelessWidget {
  const PetToneScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'How firm should Gaâmtachi be?',
      children: [WH('How firm should Gaâmtachi be?'), WPetTone()],
    );
  }
}

/// Log out
class LogOutScreen extends StatelessWidget {
  const LogOutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(title: 'Log out', children: [WH('Log out?'), WLogOut()]);
  }
}

/// Language
class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Language',
      children: [
        WLanguagePicker(),
        WS(
          'Safety help and reminders work in both languages. Some wording is still being reviewed.',
        ),
        WBtn('Done', to: kBack, primary: true),
      ],
    );
  }
}

/// Appearance
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Appearance',
      children: [
        WH('Appearance'),
        WAppearancePicker(),
        WBtn('Done', to: kBack, primary: true),
      ],
    );
  }
}

/// Home-screen widget switch with privacy warning.
class _HomeWidgetSwitch extends StatelessWidget {
  const _HomeWidgetSwitch();

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final enabled = store.widgetEnabled;
    return Material(
      color: _cardColor(context),
      borderRadius: BorderRadius.circular(16),
      child: SwitchListTile(
        value: enabled,
        onChanged: (v) => store.setWidgetEnabled(v),
        title: const Text(
          'Home-screen widget',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: const Text(
          'The pet\'s expression changes when a dose is late or missed, so anyone who can see your screen can tell your status.',
        ),
      ),
    );
  }

  Color _cardColor(BuildContext context) {
    final bright = Theme.of(context).brightness == Brightness.light;
    return bright ? const Color(0xFFF5F5F5) : const Color(0xFF1E1E1E);
  }
}

/// Delete my account
class DeleteAccountScreen extends StatelessWidget {
  const DeleteAccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Delete my account',
      children: [
        WH('Delete my account'),
        WP(
          s.backupAvailable
              ? 'This removes your backup from your cloud storage, your Advisor consent and counts, and the records on this phone. Signing out of Google or Apple is not part of it.'
              : 'This removes your Advisor consent and counts, and the records on this phone. Signing out of Google or Apple is not part of it.',
        ),
        WCheck('Also erase the data on this phone', on: false),
        WCheck('I understand this is permanent', on: false),
        WBtn(
          'Delete my account',
          to: R.main,
          primary: true,
          act: (c) => StoreScope.of(c).deleteAccount(),
        ),
        WLink('Cancel', to: R.settings),
      ],
    );
  }
}
