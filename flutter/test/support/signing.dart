import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:gaamtachi/security/signed_envelope.dart';

/// Test-only signer. Mirrors what `tool/sign_payload.py` does for real files.
class TestSigner {
  TestSigner._(this.keyId, this._pair, this.trusted);

  final String keyId;
  final SimpleKeyPair _pair;
  final TrustedKey trusted;

  static Future<TestSigner> create({String keyId = 'k1', int seedByte = 7}) async {
    final ed = Ed25519();
    final pair = await ed.newKeyPairFromSeed(List<int>.filled(32, seedByte));
    final pub = await pair.extractPublicKey();
    return TestSigner._(keyId, pair, TrustedKey(keyId, pub.bytes));
  }

  SignedEnvelope get verifier => SignedEnvelope([trusted]);

  /// A complete signed file as a string.
  Future<String> sign({
    required String type,
    required int version,
    required Map<String, Object?> data,
    DateTime? issuedAt,
    DateTime? effectiveFrom,
    DateTime? expiresAt,
  }) async {
    final payload = utf8.encode(jsonEncode({
      'type': type,
      'version': version,
      'issuedAt': (issuedAt ?? DateTime.utc(2026, 10, 1)).toUtc().toIso8601String(),
      if (effectiveFrom != null) 'effectiveFrom': effectiveFrom.toUtc().toIso8601String(),
      if (expiresAt != null) 'expiresAt': expiresAt.toUtc().toIso8601String(),
      'data': data,
    }));
    final sig = await Ed25519().sign(SignedEnvelope.signedBytes(payload), keyPair: _pair);
    return jsonEncode({
      'keyId': keyId,
      'payload': base64Encode(payload),
      'signature': base64Encode(sig.bytes),
    });
  }

  /// Same file with one byte of the content changed after signing.
  static String tamper(String envelope) {
    final m = jsonDecode(envelope) as Map<String, Object?>;
    final p = utf8.decode(base64Decode(m['payload']! as String)).replaceFirst('version', 'versioN');
    m['payload'] = base64Encode(utf8.encode(p));
    return jsonEncode(m);
  }
}
