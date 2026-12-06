import 'package:flutter/widgets.dart';

import '../services/auth/google_web_identity.dart';

class GoogleWebSignInButton extends StatelessWidget {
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
  Widget build(BuildContext context) => const SizedBox.shrink();
}
