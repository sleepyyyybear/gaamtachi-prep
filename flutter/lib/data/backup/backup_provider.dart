/// Where the encrypted files live: the person's own cloud account.
///
/// A provider is a flat folder of named files that only this app can see:
///  - Google Drive: the hidden `appDataFolder` (scope `drive.appdata`).
///  - iCloud: the app's private CloudKit database.
/// The provider holds ciphertext only. It never sees the key.
enum BackupProviderKind { drive, icloud }

/// A file with this name already exists and `overwrite` was false: another phone wrote first.
class BackupNameTaken implements Exception {
  const BackupNameTaken(this.name);
  final String name;
  @override
  String toString() => 'BackupNameTaken: $name';
}

/// The sign-in with the cloud account has lapsed or was never given. Needs a person present.
class BackupAuthLost implements Exception {
  const BackupAuthLost([this.reason = '']);
  final String reason;
  @override
  String toString() => 'BackupAuthLost: $reason';
}

/// The cloud account is full or the provider refused the write for space.
class BackupQuotaExceeded implements Exception {
  const BackupQuotaExceeded();
  @override
  String toString() => 'BackupQuotaExceeded';
}

abstract class BackupProvider {
  BackupProviderKind get kind;

  /// Names of every file in the app's folder.
  Future<List<String>> list();

  /// The file's bytes, or null when it does not exist.
  Future<List<int>?> read(String name);

  /// Creates or (with [overwrite]) replaces a file. Without it, an existing name throws
  /// [BackupNameTaken], which is how two phones writing the same chunk find out.
  Future<void> write(String name, List<int> bytes, {bool overwrite = false});

  Future<void> delete(String name);
}

/// Resolves a provider for a kind. [interactive] may show a sign-in or permission screen;
/// when false it must stay silent and throw [BackupAuthLost] if it cannot proceed.
typedef BackupProviderFactory = Future<BackupProvider> Function(BackupProviderKind kind, {required bool interactive});

/// For tests and the prototype.
class InMemoryBackupProvider implements BackupProvider {
  InMemoryBackupProvider({this.kind = BackupProviderKind.drive});

  @override
  final BackupProviderKind kind;
  final Map<String, List<int>> files = <String, List<int>>{};

  /// Tests set this to simulate a lapsed sign-in or a network failure on the next call.
  Object? failWith;

  void _maybeFail() {
    final f = failWith;
    if (f != null) {
      failWith = null;
      throw f;
    }
  }

  @override
  Future<List<String>> list() async {
    _maybeFail();
    return files.keys.toList();
  }

  @override
  Future<List<int>?> read(String name) async {
    _maybeFail();
    final b = files[name];
    return b == null ? null : List<int>.of(b);
  }

  @override
  Future<void> write(String name, List<int> bytes, {bool overwrite = false}) async {
    _maybeFail();
    if (!overwrite && files.containsKey(name)) throw BackupNameTaken(name);
    files[name] = List<int>.of(bytes);
  }

  @override
  Future<void> delete(String name) async {
    _maybeFail();
    files.remove(name);
  }
}
