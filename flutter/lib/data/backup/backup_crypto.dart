import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

class BackupCorrupt implements Exception {
  const BackupCorrupt(this.index);
  final int index;
  @override
  String toString() => 'BackupCorrupt: chunk $index failed to open';
}

/// All backup cryptography. Everything runs on the phone; the cloud provider only ever holds
/// ciphertext in files it cannot read.
///
/// - Key: 32 random bytes made on the phone (no password, no key derivation). It is kept in
///   the platform key store and can be copied out by the person (see BackupKeyCodec).
/// - Chunk: AES-256-GCM. The associated data binds the chunk to its place: the hash of the
///   previous chunk and its index. Dropping, reordering or splicing chunks makes decryption fail.
/// - Chain: hash_n = sha256(hash_{n-1} || envelope_n), hex. Only used inside the associated
///   data now; no server checks it.
class BackupCrypto {
  const BackupCrypto();

  static final AesGcm _aes = AesGcm.with256bits();
  static final Sha256 _sha = Sha256();

  static const int keyLength = 32;
  static const int _padTo = 1024;

  /// The file that says which phone is the active one (cooperative, not enforced).
  static const String markerName = 'active.bin';

  static List<int> newKey() {
    final r = Random.secure();
    return List<int>.generate(keyLength, (_) => r.nextInt(256));
  }

  /// `chunk-000007.bin`: zero padded, so a plain sort is the chain order.
  static String chunkName(int index) => 'chunk-${index.toString().padLeft(6, '0')}.bin';

  static final RegExp _chunkRe = RegExp(r'^chunk-(\d{6})\.bin$');

  /// The index in a chunk file name, or null for any other file.
  static int? chunkIndex(String name) {
    final m = _chunkRe.firstMatch(name);
    return m == null ? null : int.parse(m.group(1)!);
  }

  static String chainHash(String prev, List<int> envelope) {
    final h = _sha.toSync().hashSync([...utf8.encode(prev), ...envelope]);
    return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static List<int> _aad(String prev, int index) => utf8.encode('$prev|$index');

  /// JSON, padded with spaces to a multiple of 1 KiB so the size says little.
  static List<int> encode(List<Map<String, Object?>> events) {
    var text = jsonEncode({'v': 1, 'events': events});
    final rem = text.length % _padTo;
    if (rem != 0) text = text.padRight(text.length + (_padTo - rem));
    return utf8.encode(text);
  }

  static List<Map<String, Object?>> decode(List<int> plain) {
    final m = jsonDecode(utf8.decode(plain)) as Map<String, Object?>;
    return [for (final e in m['events']! as List) Map<String, Object?>.from(e as Map)];
  }

  Future<List<int>> seal(List<int> key, List<int> plain, String prev, int index) async {
    final box = await _aes.encrypt(plain, secretKey: SecretKey(key), aad: _aad(prev, index));
    return box.concatenation(); // nonce | ciphertext | tag
  }

  /// Throws [BackupCorrupt] if the key is wrong or the chunk was altered or moved.
  Future<List<int>> open(List<int> key, List<int> envelope, String prev, int index) async {
    try {
      final box = SecretBox.fromConcatenation(envelope,
          nonceLength: _aes.nonceLength, macLength: _aes.macAlgorithm.macLength);
      return await _aes.decrypt(box, secretKey: SecretKey(key), aad: _aad(prev, index));
    } on SecretBoxAuthenticationError {
      throw BackupCorrupt(index);
    } on ArgumentError {
      throw BackupCorrupt(index);
    }
  }

  /// The active-phone marker: the phone's random id, sealed with the backup key.
  Future<List<int>> sealMarker(List<int> key, String device) =>
      seal(key, utf8.encode(jsonEncode({'device': device})), 'marker', 0);

  /// The device id inside a marker. Throws [BackupCorrupt] for a wrong key.
  Future<String> openMarker(List<int> key, List<int> envelope) async {
    final plain = await open(key, envelope, 'marker', 0);
    try {
      return (jsonDecode(utf8.decode(plain)) as Map)['device'] as String;
    } catch (_) {
      throw const BackupCorrupt(-1);
    }
  }
}
