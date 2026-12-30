// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../kit.dart';

/// Settings
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Settings',
      back: false,
      nav: 3,
      children: [
        WH('Settings'),
        WS('My PrEP'),
        WRow('My schedule', to: R.myPrEP),
        WS('Privacy'),
        WRow('Privacy and reminders', to: R.privacy),
        WS('Your pet'),
        WRow('Change pet', to: R.companionSettings),
        WRow('Pet settings', to: R.petTone),
        WS('Account'),
        WRow('Appearance', to: R.appearance),
        WRow('Language', to: R.language),
        WLogOut(),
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
        WSwitch('Sends my reminders', on: true, setting: 'remindersHere'),
        WSwitch(
          'Hide the app when I leave it',
          on: false,
          setting: 'hideOnLeave',
        ),
        WRow('PIN lock', to: R.pinSettings),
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

/// Pet settings
class PetToneScreen extends StatelessWidget {
  const PetToneScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Pet settings',
      children: [WH('Pet settings'), WPetTone()],
    );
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
          s.backendBackupAvailable
              ? 'This removes your account event history, your Advisor consent and counts, and the records on this phone. Signing out of Google or Apple is not part of it.'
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
