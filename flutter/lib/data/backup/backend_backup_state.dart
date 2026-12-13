import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class BackendBackupState {
  BackendBackupState({
    this.pullCursor,
    this.sessionFingerprint,
    Set<String>? uploadedIds,
  }) : uploadedIds = uploadedIds ?? <String>{};

  String? pullCursor;
  String? sessionFingerprint;
  final Set<String> uploadedIds;

  Map<String, Object?> toJson() => {
    'pullCursor': pullCursor,
    'sessionFingerprint': sessionFingerprint,
    'uploadedIds': uploadedIds.toList(),
  };

  factory BackendBackupState.fromJson(Map<String, Object?> json) =>
      BackendBackupState(
        pullCursor: json['pullCursor'] as String?,
        sessionFingerprint: json['sessionFingerprint'] as String?,
        uploadedIds: {
          ...((json['uploadedIds'] as List?) ?? const []).cast<String>(),
        },
      );
}

abstract class BackendBackupStateStore {
  Future<BackendBackupState> read();
  Future<void> write(BackendBackupState state);
  Future<void> clear();
}

class InMemoryBackendBackupStateStore implements BackendBackupStateStore {
  BackendBackupState _state = BackendBackupState();

  @override
  Future<BackendBackupState> read() async => _state;

  @override
  Future<void> write(BackendBackupState state) async => _state = state;

  @override
  Future<void> clear() async => _state = BackendBackupState();
}

class SecureBackendBackupStateStore implements BackendBackupStateStore {
  SecureBackendBackupStateStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions.defaultOptions,
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  final FlutterSecureStorage _storage;
  static const _key = 'backend_backup_state_v1';

  @override
  Future<BackendBackupState> read() async {
    final value = await _storage.read(key: _key);
    if (value == null) return BackendBackupState();
    return BackendBackupState.fromJson(
      Map<String, Object?>.from(jsonDecode(value) as Map),
    );
  }

  @override
  Future<void> write(BackendBackupState state) =>
      _storage.write(key: _key, value: jsonEncode(state.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
