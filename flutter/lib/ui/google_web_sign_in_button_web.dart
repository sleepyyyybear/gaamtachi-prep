import 'dart:async';

import 'package:google_sign_in_web/web_only.dart' as google_web;
import 'package:material_ui/material_ui.dart';

import '../services/auth/google_web_identity.dart';

class GoogleWebSignInButton extends StatefulWidget {
  const GoogleWebSignInButton({
    super.key,
    required this.identity,
    required this.onSignIn,
    required this.onError,
  });

  final GoogleWebIdentity identity;
  final VoidCallback onSignIn;
  final ValueChanged<Object> onError;

  @override
  State<GoogleWebSignInButton> createState() => _GoogleWebSignInButtonState();
}

class _GoogleWebSignInButtonState extends State<GoogleWebSignInButton> {
  StreamSubscription<void>? _signInSubscription;
  StreamSubscription<Object>? _errorSubscription;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(GoogleWebSignInButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity) {
      _stopListening();
      _listen();
    }
  }

  void _listen() {
    _signInSubscription = widget.identity.signIns.listen((_) {
      widget.onSignIn();
    });
    _errorSubscription = widget.identity.errors.listen(widget.onError);
  }

  void _stopListening() {
    unawaited(_signInSubscription?.cancel());
    unawaited(_errorSubscription?.cancel());
  }

  @override
  void dispose() {
    _stopListening();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 280,
      height: 48,
      child: google_web.renderButton(
        configuration: google_web.GSIButtonConfiguration(
          text: google_web.GSIButtonText.continueWith,
          theme: google_web.GSIButtonTheme.outline,
          size: google_web.GSIButtonSize.large,
          shape: google_web.GSIButtonShape.rectangular,
          minimumWidth: 260,
        ),
      ),
    ),
  );
}
