import 'package:material_ui/material_ui.dart';

import '../app/routes.dart';
import '../app/theme.dart';
import '../domain/companion.dart';
import '../domain/pet_name.dart';
import '../l10n/l10n.dart';
import '../store/store_scope.dart';
import 'pet.dart';

/// Choose the companion (puppy or kitten) and give it a name.
/// [firstRun]: shown once after sign-in, then continues to Home.
/// Otherwise it is the Settings version, which saves and goes back.
class WCompanionPicker extends StatefulWidget {
  const WCompanionPicker({super.key, this.firstRun = false});
  final bool firstRun;

  @override
  State<WCompanionPicker> createState() => _WCompanionPickerState();
}

class _WCompanionPickerState extends State<WCompanionPicker> {
  PetSpecies? _species;
  TextEditingController? _name;
  PetNameProblem? _problem;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name == null) {
      final s = StoreScope.of(context);
      _species = s.petSpecies;
      // Settings opens with the current name; first run starts empty and suggests the default.
      _name = TextEditingController(
        text: widget.firstRun && !s.companionChosen ? '' : s.petName,
      );
    }
  }

  @override
  void dispose() {
    _name?.dispose();
    super.dispose();
  }

  static String _message(PetNameProblem p) {
    switch (p) {
      case PetNameProblem.tooShort:
        return 'Use at least 2 letters.';
      case PetNameProblem.tooLong:
        return 'Use at most 16 characters.';
      case PetNameProblem.contactInfo:
        return 'A name cannot hold a phone number, email or link.';
      case PetNameProblem.badCharacters:
        return 'Use letters, numbers, spaces, - or \' only.';
      case PetNameProblem.notAllowed:
        return 'Please pick a different name.';
      case PetNameProblem.healthTerm:
        return 'Please pick a name that is not a health word. Your pet\'s name can show on your lock screen.';
    }
  }

  void _save(BuildContext context) {
    final s = StoreScope.of(context);
    var text = _name!.text.trim();
    if (text.isEmpty) {
      text = L10n.defaultPetName; // leaving it blank keeps the default
    }
    final problem = s.setCompanion(_species!, text);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    final nav = Navigator.of(context);
    if (widget.firstRun) {
      nav.pushNamedAndRemoveUntil(R.home, (_) => false);
    } else {
      nav.pop();
    }
  }

  Widget _card(PetSpecies sp, String label, String sub) {
    final on = _species == sp;
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        label: tr(label),
        child: InkWell(
          borderRadius: BorderRadius.circular(WRadius.row),
          onTap: () => setState(() => _species = sp),
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 14),
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              borderRadius: BorderRadius.circular(WRadius.row),
              border: Border.all(
                color: on ? WColors.accentFor(context) : Colors.transparent,
                width: 3,
              ),
            ),
            child: Column(
              children: [
                WPet(
                  species: sp,
                  size: 110,
                  label: label,
                  outfit: const <String>{},
                ),
                Text(
                  context.tr(label),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(context.tr(sub), textAlign: TextAlign.center),
                if (on)
                  Text(
                    context.tr('Chosen'),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: WColors.accentFor(context),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _card(PetSpecies.dog, 'Puppy', 'Cheerful, always waiting for you'),
            const SizedBox(width: 12),
            _card(PetSpecies.cat, 'Kitten', 'Gentle and quiet'),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          maxLength: PetNameFilter.maxLength,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
          decoration: InputDecoration(
            labelText: context.tr('Your pet\'s name'),
            hintText: L10n.defaultPetName,
            errorText: _problem == null
                ? null
                : context.tr(_message(_problem!)),
            errorMaxLines: 3,
            border: const OutlineInputBorder(),
          ),
        ),
        Text(
          context.tr(
            widget.firstRun
                ? 'You can change the animal and the name any time in Settings.'
                : 'Your days, coins and history stay the same.',
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: () => _save(context),
            child: Text(context.tr(widget.firstRun ? 'Continue' : 'Save')),
          ),
        ),
      ],
    );
  }
}
