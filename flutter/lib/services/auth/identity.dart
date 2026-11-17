/// Who the person signs in as. Google works on both phones; Apple only on iOS.
///
/// The app uses an identity for two separate things, which never share a token:
///  1. the Advisor (an identity token is exchanged once for a server session, see
///     advisor_session.dart), and
///  2. the person's own cloud storage for the backup (Drive access token, or iCloud).
enum IdentityKind { google, apple }

/// What a sign-in produced: a signed identity token for our server, and the raw nonce when one
/// was used (Apple).
class IdentityToken {
  const IdentityToken(this.kind, this.token, {this.nonce});
  final IdentityKind kind;
  final String token;
  final String? nonce;
}

/// The person closed the sign-in sheet. Not an error to show.
class IdentityCancelled implements Exception {
  const IdentityCancelled();
  @override
  String toString() => 'IdentityCancelled';
}

/// Sign-in could not be completed (no token, provider error, offline).
class IdentityFailed implements Exception {
  const IdentityFailed([this.reason = '']);
  final String reason;
  @override
  String toString() => 'IdentityFailed: $reason';
}

abstract class IdentityPort {
  IdentityKind get kind;

  /// Interactive: may show the provider's sign-in sheet. Throws [IdentityCancelled] or
  /// [IdentityFailed].
  Future<IdentityToken> signIn();

  Future<void> signOut();
}

/// For tests: signs in with a fixed token, or fails or cancels when told to.
class FakeIdentity implements IdentityPort {
  FakeIdentity(this.kind, {this.token = 'fake-id-token', this.nonce});
  @override
  final IdentityKind kind;
  String token;
  String? nonce;
  Object? failWith;
  int signIns = 0;
  int signOuts = 0;

  @override
  Future<IdentityToken> signIn() async {
    signIns++;
    final f = failWith;
    if (f != null) throw f;
    return IdentityToken(kind, token, nonce: nonce);
  }

  @override
  Future<void> signOut() async => signOuts++;
}
