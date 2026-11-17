import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'backup_provider.dart';

/// Where this phone is in the backup chain, and which events the cloud copy has.
class BackupState {
  BackupState({
    this.chainHash = '',
    this.chunkCount = 0,
    Set<String>? uploadedIds,
  }) : uploadedIds = uploadedIds ?? <String>{};

  String chainHash;
  int chunkCount;
  final Set<String> uploadedIds;

  Map<String, Object?> toJson() => {
        'chainHash': chainHash,
        'chunkCount': chunkCount,
        'ids': uploadedIds.toList(),
      };

  factory BackupState.fromJson(Map<String, Object?> j) => BackupState(
        chainHash: j['chainHash'] as String? ?? '',
        chunkCount: j['chunkCount'] as int? ?? 0,
        uploadedIds: {...((j['ids'] as List?) ?? const []).cast<String>()},
      );
}

String _newDeviceId() {
  final r = Random.secure();
  return List<int>.generate(16, (_) => r.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// The 32-byte backup key. It lives in the platform key store, never in the event database.
///
/// Android: Block Store (end-to-end encrypted cloud copy when the phone allows it) with a
/// local keystore copy. iOS: the Keychain, this phone only. A person who never copies the key
/// out and loses every phone cannot restore. There is no escrow anywhere.
abstract class BackupKeyStore {
  Future<List<int>?> read();
  Future<void> write(List<int> key);
  Future<void> clear();
}

class InMemoryBackupKeyStore implements BackupKeyStore {
  List<int>? _key;
  @override
  Future<List<int>?> read() async => _key == null ? null : List<int>.of(_key!);
  @override
  Future<void> write(List<int> key) async => _key = List<int>.of(key);
  @override
  Future<void> clear() async => _key = null;
}

/// Reads and writes the key through [FlutterSecureStorage] (Android keystore-backed
/// encrypted preferences, iOS Keychain, this device only), and mirrors it into Android's
/// Block Store through a small platform channel so a new Android phone can find it again.
///
/// The channel `gaamtachi/blockstore` is implemented in platform/android/BlockStoreChannel.kt
/// (`save(bytes)`, `read()`, `delete()`, `isEndToEndEncryptionAvailable()`). Where the channel
/// is missing (iOS, tests, an older phone) the mirror is skipped silently.
class SecureBackupKeyStore implements BackupKeyStore {
  SecureBackupKeyStore({FlutterSecureStorage? storage, MethodChannel? blockStore})
      : _s = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            ),
        _bs = blockStore ?? const MethodChannel('gaamtachi/blockstore');
  final FlutterSecureStorage _s;
  final MethodChannel _bs;
  static const _kKey = 'backup_key_v2';

  @override
  Future<List<int>?> read() async {
    final v = await _s.read(key: _kKey);
    if (v != null) return base64Decode(v);
    // A new Android phone: the key may have come back through Block Store.
    try {
      final b = await _bs.invokeMethod<List<Object?>>('read');
      if (b != null && b.length == 32) return [for (final x in b) (x! as int) & 0xff];
    } on MissingPluginException {
      // not Android, or the channel is not installed
    } on PlatformException {
      // Block Store unavailable
    }
    return null;
  }

  @override
  Future<void> write(List<int> key) async {
    await _s.write(key: _kKey, value: base64Encode(key));
    try {
      await _bs.invokeMethod<void>('save', {'key': Uint8List.fromList(key)});
    } on MissingPluginException {
      // skip
    } on PlatformException {
      // skip
    }
  }

  /// True when Block Store can keep an end-to-end encrypted cloud copy (Android 9+ with a
  /// screen lock). The screen that shows the key says so, so the person knows whether the
  /// manual copy matters more.
  Future<bool> cloudCopyAvailable() async {
    try {
      return await _bs.invokeMethod<bool>('isEndToEndEncryptionAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> clear() async {
    await _s.delete(key: _kKey);
    try {
      await _bs.invokeMethod<void>('delete');
    } on MissingPluginException {
      // skip
    } on PlatformException {
      // skip
    }
  }
}

/// Everything else the phone remembers about the backup: chain position, which provider,
/// this phone's random id, and two flags. None of it is secret.
abstract class BackupStore {
  Future<BackupProviderKind?> readProvider();
  Future<void> writeProvider(BackupProviderKind? kind);

  /// This phone's random id for the active-phone marker. Made on first use, gone after [clear].
  Future<String> deviceId();

  /// Set when the marker in the cloud names another phone. The app shows a notice and the
  /// person chooses; nothing signs this phone out.
  Future<bool> readDisplaced();
  Future<void> writeDisplaced(bool value);

  /// True once the person has seen the key screen and tapped that they saved it.
  Future<bool> readKeySaved();
  Future<void> writeKeySaved(bool value);

  Future<BackupState> readState();
  Future<void> writeState(BackupState s);
  Future<void> clear();
}

class InMemoryBackupStore implements BackupStore {
  BackupProviderKind? _provider;
  String? _device;
  bool _displaced = false;
  bool _saved = false;
  BackupState _state = BackupState();
  @override
  Future<BackupProviderKind?> readProvider() async => _provider;
  @override
  Future<void> writeProvider(BackupProviderKind? kind) async => _provider = kind;
  @override
  Future<String> deviceId() async => _device ??= _newDeviceId();
  @override
  Future<bool> readDisplaced() async => _displaced;
  @override
  Future<void> writeDisplaced(bool value) async => _displaced = value;
  @override
  Future<bool> readKeySaved() async => _saved;
  @override
  Future<void> writeKeySaved(bool value) async => _saved = value;
  @override
  Future<BackupState> readState() async => _state;
  @override
  Future<void> writeState(BackupState s) async => _state = s;
  @override
  Future<void> clear() async {
    _provider = null;
    _device = null;
    _displaced = false;
    _saved = false;
    _state = BackupState();
  }
}

class SecureBackupStore implements BackupStore {
  SecureBackupStore({FlutterSecureStorage? storage})
      : _s = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            );
  final FlutterSecureStorage _s;
  static const _kState = 'backup_state_v2';
  static const _kProvider = 'backup_provider_v2';
  static const _kDevice = 'backup_device_v2';
  static const _kDisplaced = 'backup_displaced_v2';
  static const _kSaved = 'backup_key_saved_v2';

  @override
  Future<BackupProviderKind?> readProvider() async {
    final v = await _s.read(key: _kProvider);
    for (final k in BackupProviderKind.values) {
      if (k.name == v) return k;
    }
    return null;
  }

  @override
  Future<void> writeProvider(BackupProviderKind? kind) =>
      kind == null ? _s.delete(key: _kProvider) : _s.write(key: _kProvider, value: kind.name);

  @override
  Future<BackupState> readState() async {
    final v = await _s.read(key: _kState);
    if (v == null) return BackupState();
    return BackupState.fromJson(Map<String, Object?>.from(jsonDecode(v) as Map));
  }

  @override
  Future<void> writeState(BackupState s) => _s.write(key: _kState, value: jsonEncode(s.toJson()));

  @override
  Future<String> deviceId() async {
    final v = await _s.read(key: _kDevice);
    if (v != null) return v;
    final id = _newDeviceId();
    await _s.write(key: _kDevice, value: id);
    return id;
  }

  @override
  Future<bool> readDisplaced() async => await _s.read(key: _kDisplaced) == '1';

  @override
  Future<void> writeDisplaced(bool value) =>
      value ? _s.write(key: _kDisplaced, value: '1') : _s.delete(key: _kDisplaced);

  @override
  Future<bool> readKeySaved() async => await _s.read(key: _kSaved) == '1';

  @override
  Future<void> writeKeySaved(bool value) =>
      value ? _s.write(key: _kSaved, value: '1') : _s.delete(key: _kSaved);

  @override
  Future<void> clear() async {
    for (final k in [_kState, _kProvider, _kDevice, _kDisplaced, _kSaved]) {
      await _s.delete(key: k);
    }
  }
}
