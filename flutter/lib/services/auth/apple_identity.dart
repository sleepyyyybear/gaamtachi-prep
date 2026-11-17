import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'identity.dart';

/// Sign in with Apple through the `sign_in_with_apple` package. iOS only in this app.
///
/// Asks for no name and no email (empty scopes): the server only needs the stable `sub`. A raw
/// nonce is made on the phone; Apple gets its SHA-256 (hex) and our server gets the raw value to
/// check against the token's `nonce` claim. Written from the package documentation, not compiled.
///
/// Apple's identity token lasts about 10 minutes and cannot be refreshed in the app, so it is
/// exchanged for a server session straight away (see advisor_session.dart).
class AppleIdentity implements IdentityPort {
  const AppleIdentity();

  @override
  IdentityKind get kind => IdentityKind.apple;

  static String _nonce() {
    final r = Random.secure();
    return base64UrlEncode(List<int>.generate(32, (_) => r.nextInt(256))).replaceAll('=', '');
  }

  @override
  Future<IdentityToken> signIn() async {
    final raw = _nonce();
    final hashed = Sha256().toSync().hashSync(utf8.encode(raw)).bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    try {
      final c = await SignInWithApple.getAppleIDCredential(scopes: const [], nonce: hashed);
      final t = c.identityToken;
      if (t == null || t.isEmpty) throw const IdentityFailed('no identity token');
      return IdentityToken(IdentityKind.apple, t, nonce: raw);
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) throw const IdentityCancelled();
      throw IdentityFailed(e.code.name);
    }
  }

  /// Apple has no app-side sign-out. The person revokes access in their Apple ID settings.
  @override
  Future<void> signOut() async {}
}
