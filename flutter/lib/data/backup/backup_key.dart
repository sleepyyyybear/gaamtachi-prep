import 'package:cryptography/cryptography.dart';

/// The backup key as text a person can write down or paste.
///
/// 32 bytes -> 52 Crockford base32 characters + 4 checksum characters, shown in groups of 4:
///   `7J3K-9QWE-...` (14 groups). Crockford's alphabet has no I, L, O or U, and reading
/// O as 0 and I or L as 1 is accepted, so a handwritten copy survives common slips. The checksum
/// (first 20 bits of SHA-256 of the key) catches a typo before the key is ever tried.
class BackupKeyCodec {
  const BackupKeyCodec._();

  static const String _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const int _dataChars = 52;
  static const int _checkChars = 4;

  static String _b32(List<int> bytes) {
    final sb = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (final b in bytes) {
      buffer = (buffer << 8) | (b & 0xff);
      bits += 8;
      while (bits >= 5) {
        sb.write(_alphabet[(buffer >> (bits - 5)) & 31]);
        bits -= 5;
        buffer &= (1 << bits) - 1;
      }
    }
    if (bits > 0) sb.write(_alphabet[(buffer << (5 - bits)) & 31]);
    return sb.toString();
  }

  static String _check(List<int> key) {
    final h = Sha256().toSync().hashSync(key).bytes;
    return _b32(h.sublist(0, 3)).substring(0, _checkChars); // 3 bytes = 24 bits -> 5 chars, keep 4 (20 bits)
  }

  /// Grouped text for a 32-byte key.
  static String encode(List<int> key) {
    if (key.length != 32) throw ArgumentError('the backup key must be 32 bytes');
    final raw = _b32(key) + _check(key);
    return [for (var i = 0; i < raw.length; i += 4) raw.substring(i, i + 4)].join('-');
  }

  /// The key, or null when the text is not a whole, correct key (wrong length, a character
  /// outside the alphabet, or a checksum that does not match).
  static List<int>? decode(String text) {
    final t = text
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-_]'), '')
        .replaceAll('O', '0')
        .replaceAll('I', '1')
        .replaceAll('L', '1');
    if (t.length != _dataChars + _checkChars) return null;
    final out = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < _dataChars; i++) {
      final v = _alphabet.indexOf(t[i]);
      if (v < 0) return null;
      buffer = (buffer << 5) | v;
      bits += 5;
      if (bits >= 8) {
        out.add((buffer >> (bits - 8)) & 0xff);
        bits -= 8;
        buffer &= (1 << bits) - 1;
      }
    }
    if (out.length != 32 || buffer != 0) return null; // the 4 spare bits must be zero
    return t.substring(_dataChars) == _check(out) ? out : null;
  }
}
