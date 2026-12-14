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
    final isGoogle = kind == IdentityKind.google;
    final label = isGoogle ? 'Continue with Google' : 'Continue with Apple';
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: isGoogle
          ? OutlinedButton(
              onPressed: () => _go(kind),
              style: OutlinedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: WColors.ink,
                side: BorderSide(color: WColors.lineFor(context), width: 2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const _GoogleMark(),
                  const SizedBox(width: 8),
                  Text(context.tr(label)),
                ],
              ),
            )
          : FilledButton(
              onPressed: () => _go(kind),
              style: FilledButton.styleFrom(
                backgroundColor: WColors.ink,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const _AppleMark(),
                  const SizedBox(width: 8),
                  Text(context.tr(label)),
                ],
              ),
            ),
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
        for (var index = 0; index < s.advisorSignInChoices.length; index++) ...[
          if (index > 0) const WGap(8),
          _signInButton(s, s.advisorSignInChoices[index]),
        ],
      ],
    );
  }
}

class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) => const Text(
    'G',
    style: TextStyle(
      color: Color(0xFF4285F4),
      fontSize: 24,
      fontWeight: FontWeight.w900,
    ),
  );
}

class _AppleMark extends StatelessWidget {
  const _AppleMark();

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(size: Size(22, 22), painter: _AppleMarkPainter());
}

class _AppleMarkPainter extends CustomPainter {
  const _AppleMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.save();
    canvas.scale(scale);
    final paint = Paint()..color = Colors.white;
    final body = Path()
      ..moveTo(12, 8)
      ..cubicTo(10, 8, 8.8, 6.8, 6.9, 6.8)
      ..cubicTo(3.9, 6.8, 2, 10.1, 2, 13.8)
      ..cubicTo(2, 17.7, 5, 22, 8, 22)
      ..cubicTo(9.4, 22, 10.3, 21.1, 12, 21.1)
      ..cubicTo(13.6, 21.1, 14.5, 22, 16, 22)
      ..cubicTo(19.2, 22, 22, 17.3, 22, 13.7)
      ..cubicTo(22, 10.2, 19.5, 7.1, 16, 7.1)
      ..cubicTo(14.3, 7.1, 13.4, 8, 12, 8)
      ..close();
    final leaf = Path()
      ..moveTo(12.4, 5.9)
      ..cubicTo(12.5, 3.2, 14.5, 1.4, 17.3, 1)
      ..cubicTo(17.2, 3.7, 15.3, 5.5, 12.4, 5.9)
      ..close();
    canvas.drawPath(body, paint);
    canvas.drawPath(leaf, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AppleMarkPainter oldDelegate) => false;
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
