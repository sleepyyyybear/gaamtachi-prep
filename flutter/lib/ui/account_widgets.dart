import 'package:material_ui/material_ui.dart';

import '../app/routes.dart';
import '../l10n/l10n.dart';
import '../services/auth/google_web_identity.dart';
import '../services/auth/identity.dart';
import '../store/app_store.dart';
import 'google_web_sign_in_button.dart';
import 'kit.dart';

Future<bool> _confirm(BuildContext context, String text, String yes) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(c.tr(text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(c).pop(false),
          child: Text(c.tr('Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(c).pop(true),
          child: Text(c.tr(yes)),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// The first screen requires account sign-in before onboarding.
class WLogin extends StatefulWidget {
  const WLogin({super.key});

  @override
  State<WLogin> createState() => _WLoginState();
}

class _WLoginState extends State<WLogin> {
  bool _busy = false;
  String? _msg;

  Future<void> _go(IdentityKind kind) async {
    if (_busy) return;
    final s = StoreScope.of(context);
    setState(() {
      _busy = true;
      _msg = null;
    });
    final result = await s.signInAtStart(kind);
    if (!mounted) return;
    if (result.choice == StartChoice.failed) {
      setState(() {
        _busy = false;
        _msg = result.message;
      });
      return;
    }
    if (result.message != null) wSnack(context, result.message!);
    Navigator.of(context).pushNamedAndRemoveUntil(R.companion, (_) => false);
    setState(() => _busy = false);
  }

  void _showGoogleSignInError(Object error) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = 'Google sign-in could not be completed. Please try again.';
    });
  }

  Widget _signInButton(AppStore store, IdentityKind kind) {
    final identity = store.session?.identities[kind];
    if (identity is GoogleWebIdentity) {
      return GoogleWebSignInButton(
        identity: identity,
        onSignIn: () => _go(kind),
        onError: _showGoogleSignInError,
      );
    }
    return WBtn(
      kind == IdentityKind.google
          ? 'Continue with Google'
          : 'Continue with Apple',
      primary: kind == store.advisorSignInChoices.first,
      act: (_) {
        _go(kind);
        return kStay;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (_busy) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(child: Text(context.tr('Signing in…'))),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
        if (s.advisorSignInChoices.isEmpty)
          WNote('Sign-in is not available in this build.', tone: 'warn'),
        for (final kind in s.advisorSignInChoices) _signInButton(s, kind),
        if (s.backendBackupAvailable) ...[
          WP(
            context.tr(
              'After sign-in, your app event history syncs with your account and can be restored on another signed-in device. This copy is not end-to-end encrypted by the app.',
            ),
          ),
          if (s.backendBackupNotice != null)
            WNote(s.backendBackupNotice!, tone: 'warn'),
        ],
      ],
    );
  }
}

/// Deletes the Advisor's server-side account data with a confirmation.
class WAdvisorDelete extends StatefulWidget {
  const WAdvisorDelete({super.key});

  @override
  State<WAdvisorDelete> createState() => _WAdvisorDeleteState();
}

class _WAdvisorDeleteState extends State<WAdvisorDelete> {
  String? _msg;

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
        WBtn(
          'Delete my Advisor data',
          act: (context) {
            () async {
              if (!await _confirm(
                context,
                'This asks the Advisor server to erase your account event history, consent record, and monthly count, and turns the Advisor off. It also resets your monthly limit.',
                'Delete',
              )) {
                return;
              }
              final message = await store.deleteAdvisorData();
              if (!mounted) return;
              setState(() => _msg = message);
              if (message == null && context.mounted) {
                wSnack(context, tr('Advisor data deleted.'));
              }
            }();
            return kStay;
          },
        ),
      ],
    );
  }
}
