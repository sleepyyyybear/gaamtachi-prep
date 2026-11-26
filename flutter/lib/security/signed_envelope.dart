import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Why a signed file was refused. Shown only in logs, never to the user.
class SignatureError implements Exception {
  const SignatureError(this.reason);
  final String reason;
  @override
  String toString() => 'SignatureError: $reason';
}

/// A public key the app trusts. The matching private key never leaves the team
/// that signs the files. Two keys can be listed at once so a key can be replaced
/// without breaking phones that have not updated yet.
class TrustedKey {
  const TrustedKey(this.id, this.publicKey);
  final String id;

  /// 32 bytes, Ed25519.
  final List<int> publicKey;
}

/// The signed content once the signature checked out.
class SignedPayload {
  const SignedPayload({
    required this.type,
    required this.version,
    required this.issuedAt,
    required this.effectiveFrom,
    required this.expiresAt,
    required this.data,
  });

  /// What the file is for, e.g. "clinical-config" or "clinic-directory". A file
  /// signed for one purpose is refused for any other.
  final String type;

  /// Goes up with every publication. A lower number than the one on the phone is refused.
  final int version;
  final DateTime issuedAt;

  /// When the content should start to apply. The phone never applies anything
  /// earlier than the moment it received it.
  final DateTime? effectiveFrom;
  final DateTime? expiresAt;
  final Map<String, Object?> data;
}

/// Envelope format (JSON):
/// ```json
/// { "keyId": "k1", "payload": "<base64 of UTF-8 JSON>", "signature": "<base64, 64 bytes>" }
/// ```
/// The signature covers the exact payload bytes, so nothing depends on how JSON
/// is formatted. A fixed prefix keeps a signature made for this app from being
/// valid for anything else.
class SignedEnvelope {
  const SignedEnvelope(this.trusted);
  final List<TrustedKey> trusted;

  static const String domain = 'gaamtachi-signed-v1\n';
  static final Ed25519 _ed = Ed25519();

  static List<int> signedBytes(List<int> payload) => [...utf8.encode(domain), ...payload];

  /// Checks the signature, the purpose, and the dates. Never trusts anything
  /// before the signature is verified. [checkExpiry] is false only when a file
  /// already accepted earlier is read back from the phone's own storage.
  Future<SignedPayload> open(
    String source, {
    required String expectedType,
    required DateTime now,
    bool checkExpiry = true,
  }) async {
    if (trusted.isEmpty) throw const SignatureError('no trusted keys configured');

    final Object? root;
    try {
      root = jsonDecode(source);
    } on FormatException {
      throw const SignatureError('envelope is not JSON');
    }
    if (root is! Map) throw const SignatureError('envelope is not an object');
    final keyId = root['keyId'];
    final payloadB64 = root['payload'];
    final sigB64 = root['signature'];
    if (keyId is! String || payloadB64 is! String || sigB64 is! String) {
      throw const SignatureError('envelope is missing fields');
    }

    final List<int> payload;
    final List<int> sig;
    try {
      payload = base64Decode(payloadB64);
      sig = base64Decode(sigB64);
    } on FormatException {
      throw const SignatureError('bad base64');
    }
    if (sig.length != 64) throw const SignatureError('bad signature length');

    TrustedKey? key;
    for (final k in trusted) {
      if (k.id == keyId) key = k;
    }
    if (key == null) throw const SignatureError('unknown key');
    if (key.publicKey.length != 32) throw const SignatureError('bad trusted key');

    final ok = await _ed.verify(
      signedBytes(payload),
      signature: Signature(sig, publicKey: SimplePublicKey(key.publicKey, type: KeyPairType.ed25519)),
    );
    if (!ok) throw const SignatureError('signature does not match');

    // From here on the content is authentic. It still has to be the right kind
    // of file, in date, and well formed.
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(payload));
    } on FormatException {
      throw const SignatureError('payload is not JSON');
    }
    if (body is! Map) throw const SignatureError('payload is not an object');
    if (body['type'] != expectedType) throw const SignatureError('wrong file type');
    final version = body['version'];
    if (version is! int || version < 1) throw const SignatureError('bad version');
    final issued = DateTime.tryParse('${body['issuedAt']}');
    if (issued == null) throw const SignatureError('bad issuedAt');
    DateTime? effective;
    if (body['effectiveFrom'] != null) {
      effective = DateTime.tryParse('${body['effectiveFrom']}');
      if (effective == null) throw const SignatureError('bad effectiveFrom');
    }
    DateTime? expires;
    if (body['expiresAt'] != null) {
      expires = DateTime.tryParse('${body['expiresAt']}');
      if (expires == null) throw const SignatureError('bad expiresAt');
      if (checkExpiry && !expires.isAfter(now)) throw const SignatureError('expired');
    }
    final data = body['data'];
    if (data is! Map) throw const SignatureError('no data');

    return SignedPayload(
      type: expectedType,
      version: version,
      issuedAt: issued,
      effectiveFrom: effective,
      expiresAt: expires,
      data: Map<String, Object?>.from(data),
    );
  }
}
