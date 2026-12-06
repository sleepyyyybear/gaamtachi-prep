import 'dart:async';
import 'dart:collection';

import 'identity.dart';

/// Google Identity Services on web supplies credentials through its rendered button event.
/// This port queues that ID token for the existing AdvisorSession sign-in exchange.
class GoogleWebIdentity implements IdentityPort {
  GoogleWebIdentity({
    required this.clientId,
    required Stream<String?> idTokens,
    required Future<void> Function() signOut,
    this.tokenWaitTimeout = const Duration(minutes: 2),
  }) : _signOut = signOut {
    _tokenSubscription = idTokens.listen(_receiveToken, onError: _receiveError);
  }

  final String clientId;
  final Future<void> Function() _signOut;
  final Duration tokenWaitTimeout;
  final Queue<IdentityToken> _tokens = Queue<IdentityToken>();
  final Queue<Completer<IdentityToken>> _waiting =
      Queue<Completer<IdentityToken>>();
  final StreamController<void> _signIns = StreamController<void>.broadcast();
  final StreamController<Object> _errors = StreamController<Object>.broadcast();
  late final StreamSubscription<String?> _tokenSubscription;

  bool get isConfigured => clientId.trim().isNotEmpty;

  /// Emits after a Google button sign-in, so the UI can start the session exchange.
  Stream<void> get signIns => _signIns.stream;

  /// Provider errors that the login screen can report without entering the app.
  Stream<Object> get errors => _errors.stream;

  @override
  IdentityKind get kind => IdentityKind.google;

  @override
  Future<IdentityToken> signIn() async {
    if (!isConfigured) {
      throw const IdentityFailed('Google OAuth client ID is not configured');
    }
    if (_tokens.isNotEmpty) return _tokens.removeFirst();

    final completer = Completer<IdentityToken>();
    _waiting.addLast(completer);
    try {
      return await completer.future.timeout(tokenWaitTimeout);
    } on TimeoutException {
      _waiting.remove(completer);
      throw const IdentityFailed('Google sign-in timed out');
    }
  }

  void _receiveToken(String? value) {
    if (!isConfigured) {
      _reportError(
        const IdentityFailed('Google OAuth client ID is not configured'),
      );
      return;
    }
    if (value == null || value.isEmpty) {
      _reportError(const IdentityFailed('Google did not return an ID token'));
      return;
    }
    final token = IdentityToken(IdentityKind.google, value);
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete(token);
    } else {
      _tokens.addLast(token);
    }
    _signIns.add(null);
  }

  void _receiveError(Object error, StackTrace stackTrace) {
    _reportError(
      error is IdentityFailed ? error : IdentityFailed(error.toString()),
    );
  }

  void _reportError(IdentityFailed error) {
    if (_waiting.isNotEmpty) _waiting.removeFirst().completeError(error);
    _errors.add(error);
  }

  @override
  Future<void> signOut() => _signOut();

  Future<void> dispose() async {
    await _tokenSubscription.cancel();
    await _signIns.close();
    await _errors.close();
  }
}
