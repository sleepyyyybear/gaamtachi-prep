import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the PIN's salt, hash and wrong-try counter are kept. Never in event history;
/// a PIN belongs to this phone only.
abstract class PinStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class MemoryPinStorage implements PinStorage {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async => data[key] = value;
  @override
  Future<void> delete(String key) async => data.remove(key);
}

/// The platform keystore, this device only.
class SecurePinStorage implements PinStorage {
  SecurePinStorage({FlutterSecureStorage? storage})
    : _s =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions.defaultOptions,
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );
  final FlutterSecureStorage _s;
  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

enum PinOutcome { ok, wrong, waiting }

class PinCheck {
  const PinCheck(
    this.outcome, {
    this.waitLeft = Duration.zero,
    this.triesLeft = 0,
  });
  final PinOutcome outcome;

  /// When [outcome] is waiting: how long until the next try is allowed.
  final Duration waitLeft;

  /// When wrong: tries left before a wait starts (0 once waiting).
  final int triesLeft;

  bool get ok => outcome == PinOutcome.ok;
}

/// A 4 to 6 digit PIN that keeps other people out of the app on a shared phone.
///
/// What it is and is not: the PIN is stored as a salted hash in the keystore and wrong
/// tries make the app wait longer each time. It is a door lock for someone holding the
/// unlocked phone. It is not strong against someone who can read the phone's storage
/// (a short PIN has few combinations), and the data itself is protected by SQLCipher.
class PinGuard {
  PinGuard(
    this.storage, {
    this.iterations = 60000,
    this.freeTries = 5,
    this.prefix = 'pin',
    Random? random,
  }) : _rnd = random ?? Random.secure();

  final PinStorage storage;
  final int iterations;

  /// Lets two PINs (main and pet-only) live side by side in the same storage.
  final String prefix;

  /// Wrong tries allowed before the app starts making the person wait.
  final int freeTries;
  final Random _rnd;

  static const int minLength = 4;
  static const int maxLength = 6;
  static const Duration firstWait = Duration(seconds: 30);
  static const Duration longestWait = Duration(minutes: 30);

  String get _salt => '$prefix.salt';
  String get _hash => '$prefix.hash';
  String get _fails => '$prefix.fails';
  String get _until => '$prefix.until';

  /// Null when the PIN is fine, else a short English reason (translated by the caller).
  static String? problem(String? pin) {
    final p = pin ?? '';
    if (!RegExp(r'^\d+$').hasMatch(p)) return 'Use digits only.';
    if (p.length < minLength || p.length > maxLength)
      return 'Use 4 to 6 digits.';
    if (RegExp(r'^(\d)\1+$').hasMatch(p))
      return 'That PIN is too easy to guess.';
    const run = '0123456789012345678909876543210987654321';
    if (run.contains(p)) return 'That PIN is too easy to guess.';
    return null;
  }

  Future<bool> get hasPin async => (await storage.read(_hash)) != null;

  Future<List<int>> _derive(String pin, List<int> salt) async {
    final k = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    ).deriveKeyFromPassword(password: pin, nonce: salt);
    return k.extractBytes();
  }

  Future<void> setPin(String pin) async {
    final salt = List<int>.generate(16, (_) => _rnd.nextInt(256));
    await storage.write(_salt, base64Encode(salt));
    await storage.write(_hash, base64Encode(await _derive(pin, salt)));
    await storage.delete(_fails);
    await storage.delete(_until);
  }

  /// How long until the next try is allowed (zero when it is allowed now).
  Future<Duration> waitLeft(DateTime now) async {
    final u = int.tryParse(await storage.read(_until) ?? '');
    if (u == null) return Duration.zero;
    final left = DateTime.fromMillisecondsSinceEpoch(u).difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  Future<PinCheck> check(String pin, DateTime now) async {
    final wait = await waitLeft(now);
    if (wait > Duration.zero)
      return PinCheck(PinOutcome.waiting, waitLeft: wait);
    final h = await storage.read(_hash);
    final s = await storage.read(_salt);
    if (h == null || s == null) return const PinCheck(PinOutcome.wrong);
    final got = await _derive(pin, base64Decode(s));
    if (_same(got, base64Decode(h))) {
      await storage.delete(_fails);
      await storage.delete(_until);
      return const PinCheck(PinOutcome.ok);
    }
    final fails = (int.tryParse(await storage.read(_fails) ?? '') ?? 0) + 1;
    await storage.write(_fails, '$fails');
    if (fails >= freeTries) {
      // 30 s, 1 min, 2 min, 4 min ... up to 30 min.
      final steps = fails - freeTries;
      var w = firstWait * (1 << (steps > 10 ? 10 : steps));
      if (w > longestWait) w = longestWait;
      await storage.write(_until, '${now.add(w).millisecondsSinceEpoch}');
      return PinCheck(PinOutcome.waiting, waitLeft: w);
    }
    return PinCheck(PinOutcome.wrong, triesLeft: freeTries - fails);
  }

  /// True when [pin] is the stored one. Does not count as a wrong try and ignores any wait:
  /// used only to compare the two PINs with each other.
  Future<bool> matches(String pin) async {
    final h = await storage.read(_hash);
    final s = await storage.read(_salt);
    if (h == null || s == null) return false;
    return _same(await _derive(pin, base64Decode(s)), base64Decode(h));
  }

  Future<void> clear() async {
    for (final k in [_salt, _hash, _fails, _until]) {
      await storage.delete(k);
    }
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a[i] ^ b[i];
    }
    return d == 0;
  }
}
