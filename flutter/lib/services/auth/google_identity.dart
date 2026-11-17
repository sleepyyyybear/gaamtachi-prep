import 'package:google_sign_in/google_sign_in.dart';

import '../../data/backup/backup_provider.dart';
import 'identity.dart';

/// Google sign-in through `google_sign_in` 7.x, plus the Drive app-data permission.
///
/// Written from the package documentation and not compiled; the names of the calls below
/// (`GoogleSignIn.instance`, `initialize`, `authenticate`, `attemptLightweightAuthentication`,
/// `authorizationClient.authorizationForScopes` / `authorizeScopes`) are the 7.x ones. If your
/// version differs, change only this file.
///
/// [serverClientId] is the OAuth "web" client id. It makes the ID token's audience a client id
/// the server knows; list every client id the server should accept in GOOGLE_CLIENT_IDS.
class GoogleIdentity implements IdentityPort {
  GoogleIdentity({required this.serverClientId, GoogleSignIn? signIn}) : _g = signIn ?? GoogleSignIn.instance;

  final String serverClientId;
  final GoogleSignIn _g;
  Future<void>? _ready;

  static const List<String> driveScopes = ['https://www.googleapis.com/auth/drive.appdata'];

  @override
  IdentityKind get kind => IdentityKind.google;

  Future<void> _init() => _ready ??= _g.initialize(serverClientId: serverClientId);

  @override
  Future<IdentityToken> signIn() async {
    await _init();
    try {
      final account = await _g.authenticate();
      final id = account.authentication.idToken;
      if (id == null || id.isEmpty) throw const IdentityFailed('no id token');
      return IdentityToken(IdentityKind.google, id);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) throw const IdentityCancelled();
      throw IdentityFailed(e.code.name);
    }
  }

  /// An access token for `drive.appdata`. Silent when the person already allowed it (access
  /// tokens last about an hour, so this is asked for on every Drive request). With
  /// [interactive] it may show the permission sheet; without it, a missing permission throws
  /// [BackupAuthLost], so a background job never opens a screen.
  Future<String> driveAccessToken({required bool interactive}) async {
    await _init();
    final client = _g.authorizationClient;
    var auth = await client.authorizationForScopes(driveScopes);
    if (auth == null) {
      // Restore the signed-in account quietly before giving up.
      await _g.attemptLightweightAuthentication();
      auth = await client.authorizationForScopes(driveScopes);
    }
    if (auth == null && interactive) {
      try {
        // Pick the account (with the Drive permission asked for up front), then make sure the
        // permission was really granted.
        await _g.authenticate(scopeHint: driveScopes);
        auth = await client.authorizationForScopes(driveScopes) ?? await client.authorizeScopes(driveScopes);
      } on GoogleSignInException catch (e) {
        if (e.code == GoogleSignInExceptionCode.canceled) throw const BackupAuthLost('cancelled');
        throw BackupAuthLost(e.code.name);
      }
    }
    if (auth == null) throw const BackupAuthLost('drive permission missing');
    return auth.accessToken;
  }

  @override
  Future<void> signOut() async {
    await _init();
    await _g.signOut();
  }
}
