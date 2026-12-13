import 'package:google_sign_in/google_sign_in.dart';

import 'identity.dart';

/// Google sign-in through `google_sign_in` 7.x.
///
/// Uses the `GoogleSignIn.instance`, `initialize`, and `authenticate` APIs from version 7.x.
///
/// [serverClientId] is the OAuth "web" client id. It makes the ID token's audience a client id
/// the server knows; list every client id the server should accept in GOOGLE_CLIENT_IDS.
class GoogleIdentity implements IdentityPort {
  GoogleIdentity({required this.serverClientId, GoogleSignIn? signIn})
    : _g = signIn ?? GoogleSignIn.instance;

  final String serverClientId;
  final GoogleSignIn _g;
  Future<void>? _ready;

  @override
  IdentityKind get kind => IdentityKind.google;

  Future<void> _init() =>
      _ready ??= _g.initialize(serverClientId: serverClientId);

  @override
  Future<IdentityToken> signIn() async {
    await _init();
    try {
      final account = await _g.authenticate();
      final id = account.authentication.idToken;
      if (id == null || id.isEmpty) throw const IdentityFailed('no id token');
      return IdentityToken(IdentityKind.google, id);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const IdentityCancelled();
      }
      throw IdentityFailed(e.code.name);
    }
  }

  @override
  Future<void> signOut() async {
    await _init();
    await _g.signOut();
  }
}
