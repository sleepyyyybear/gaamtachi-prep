import 'package:flutter/services.dart';

import 'backup_provider.dart';

/// iCloud, through the app's private CloudKit database. iOS only.
///
/// The Swift side is in platform/ios/CloudKitChannel.swift (channel `gaamtachi/cloudkit`).
/// Each backup file is one record of type `BackupFile` whose record name is the file name and
/// whose `data` field is a `CKAsset`. Saving uses `.ifServerRecordUnchanged`, so a second writer
/// to the same name gets `serverRecordChanged`, which the Swift side reports as `name_taken`.
///
/// Methods and replies:
///   `list()`                      -> `List<String>`
///   `read(name)`                  -> `Uint8List` or null
///   write(name, bytes, overwrite) -> null, or PlatformException code `name_taken`
///   delete(name)                -> null
/// Error codes: `no_account` (not signed in to iCloud), `quota` (iCloud full), `network`.
///
/// Not run on a device. Apple's forum says one CKAsset can be up to 50 GB subject to the
/// person's iCloud storage; the app keeps chunks small anyway.
class CloudKitBackupProvider implements BackupProvider {
  CloudKitBackupProvider({MethodChannel? channel}) : _c = channel ?? const MethodChannel('gaamtachi/cloudkit');
  final MethodChannel _c;

  @override
  BackupProviderKind get kind => BackupProviderKind.icloud;

  T _map<T>(PlatformException e) {
    switch (e.code) {
      case 'no_account':
        throw const BackupAuthLost('no iCloud account');
      case 'quota':
        throw const BackupQuotaExceeded();
      default:
        throw e;
    }
  }

  @override
  Future<List<String>> list() async {
    try {
      final r = await _c.invokeListMethod<String>('list');
      return r ?? <String>[];
    } on PlatformException catch (e) {
      return _map(e);
    }
  }

  @override
  Future<List<int>?> read(String name) async {
    try {
      return await _c.invokeMethod<Uint8List>('read', {'name': name});
    } on PlatformException catch (e) {
      return _map(e);
    }
  }

  @override
  Future<void> write(String name, List<int> bytes, {bool overwrite = false}) async {
    try {
      await _c.invokeMethod<void>('write', {'name': name, 'bytes': Uint8List.fromList(bytes), 'overwrite': overwrite});
    } on PlatformException catch (e) {
      if (e.code == 'name_taken') throw BackupNameTaken(name);
      _map<void>(e);
    }
  }

  @override
  Future<void> delete(String name) async {
    try {
      await _c.invokeMethod<void>('delete', {'name': name});
    } on PlatformException catch (e) {
      _map<void>(e);
    }
  }
}
