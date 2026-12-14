import 'package:material_ui/material_ui.dart';

import '../app/theme.dart' show WRadius;
import '../domain/companion.dart';
import '../l10n/l10n.dart';
import '../store/app_store.dart';
import 'kit.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: const _LoginLanguagePicker(),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Column(
                      children: [
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: WPet(
                                label: context.tr('Puppy'),
                                size: 136,
                                mood: WPetMood.calm,
                                species: PetSpecies.dog,
                                outfit: const {},
                              ),
                            ),
                            Expanded(
                              child: WPet(
                                label: context.tr('Kitten'),
                                size: 136,
                                mood: WPetMood.calm,
                                species: PetSpecies.cat,
                                outfit: const {},
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Text(
                          context.tr('Meet your companion'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: WColors.inkFor(context),
                            fontSize: 34,
                            fontWeight: FontWeight.w900,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          context.tr(
                            'A puppy or a kitten will keep you company every day. No real name, phone number or password needed.',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: WColors.quietFor(context),
                            fontSize: 18,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: const WLogin(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginLanguagePicker extends StatelessWidget {
  const _LoginLanguagePicker();
  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: WColors.cardFor(context),
        borderRadius: BorderRadius.circular(WRadius.chip),
        border: Border.all(color: WColors.lineFor(context), width: 2),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _option(context, store, AppLang.en, 'English'),
          _option(context, store, AppLang.vi, 'Tiếng Việt'),
        ],
      ),
    );
  }

  Widget _option(
    BuildContext context,
    AppStore store,
    AppLang language,
    String label,
  ) {
    final selected = store.lang == language;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(WRadius.chip),
        onTap: () => store.setLanguage(language),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? WColors.green : Colors.transparent,
            borderRadius: BorderRadius.circular(WRadius.chip),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : WColors.inkFor(context),
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
