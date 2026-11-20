// Generated screens (layout + interactions). Interactions call the store, which appends events.
import 'package:material_ui/material_ui.dart';
import '../../app/routes.dart';
import '../../l10n/l10n.dart';
import '../kit.dart';

/// Help card
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'Help card',
      children: [
        WPet(label: 'Gaâmtachi caring', size: 100, mood: WPetMood.calm),
        WBubble('I\'m here with you. Let\'s find the right help.'),
        WHelpCard(),
        WSwitch('Check on me tomorrow', on: false, sub: 'One gentle message tomorrow morning. It does not say why.', setting: 'checkIn'),
        WS('This is a fixed message, not written by AI. Gaâmtachi can\'t tell what is wrong, so please check with a clinic or emergency services.'),
      ],
    );
  }
}

/// Clinic list
class ClinicListScreen extends StatelessWidget {
  const ClinicListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return WScaffold(
      title: 'Clinic list',
      children: [
        WH('Find my clinic'),
        WClinicList(),
        WBtn(tr('Call the hotline · {hotlineNumber}', {'hotlineNumber': s.hotlineNumber}), to: null, primary: true, act: (c) { StoreScope.of(c).callHotline(); return kStay; }),
        WS('Fixed list from our backend, saved on your phone. No search, no location.'),
      ],
    );
  }
}

/// PIN lock
class PinSettingsScreen extends StatelessWidget {
  const PinSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return WScaffold(
      title: 'PIN lock',
      children: [
        WH('PIN lock'),
        WPinSettings(),
      ],
    );
  }
}
