import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Holds the database key. The key lives in the platform keystore and is
/// excluded from device backups. The account backup is the restore path.
abstract class KeyVault {
  /// 32 random bytes. Created on first call, then stable.
  Future<List<int>> getOrCreateKey();
  Future<void> deleteKey();
}

class SecureKeyVault implements KeyVault {
  SecureKeyVault({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              // This-device-only: never migrated through iCloud or device backups.
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            );

  final FlutterSecureStorage _storage;
  static const String _name = 'event_db_key_v1';

  @override
  Future<List<int>> getOrCreateKey() async {
    final existing = await _storage.read(key: _name);
    if (existing != null) return base64Decode(existing);
    final rnd = Random.secure();
    final key = List<int>.generate(32, (_) => rnd.nextInt(256));
    await _storage.write(key: _name, value: base64Encode(key));
    return key;
  }

  @override
  Future<void> deleteKey() => _storage.delete(key: _name);
}

class InMemoryKeyVault implements KeyVault {
  List<int>? _key;

  @override
  Future<List<int>> getOrCreateKey() async {
    final rnd = Random.secure();
    return _key ??= List<int>.generate(32, (_) => rnd.nextInt(256));
  }

  @override
  Future<void> deleteKey() async => _key = null;
}

/// SQLCipher raw-key syntax: x'<64 hex chars>' skips the passphrase KDF.
String sqlCipherRawKey(List<int> key) =>
    "x'${key.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}'";
