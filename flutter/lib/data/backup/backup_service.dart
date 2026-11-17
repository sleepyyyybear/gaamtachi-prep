import '../../domain/events.dart';
import '../event_repository.dart';
import 'backup_crypto.dart';
import 'backup_key.dart';
import 'backup_provider.dart';
import 'backup_state.dart';

enum BackupEnable { ok, alreadyExists, offline, authNeeded }

enum BackupRestore { ok, noBackup, badKey, wrongKey, corrupt, offline, authNeeded }

enum FinalUpload { done, nothingToDo, offline, refused }

/// What a look at the person's cloud account found. Used right after sign-in to choose between
/// restoring and starting a new backup.
enum BackupLookup { found, none, authNeeded, offline }

/// Another phone took over the active marker. This phone stops syncing until the person
/// chooses to use it again; nothing is erased.
class BackupDisplaced implements Exception {
  const BackupDisplaced();
  @override
  String toString() => 'BackupDisplaced: another phone is the active one';
}

/// Another phone wrote the next chunk first. Pull again and retry.
class BackupConflict implements Exception {
  const BackupConflict();
  @override
  String toString() => 'BackupConflict: another device uploaded first';
}

class BackupResult {
  const BackupResult({this.pulled = 0, this.pushed = 0, this.error});
  final int pulled; // events received from other phones (store must reload)
  final int pushed;
  final Object? error;
  bool get ok => error == null;
}

/// Encrypted, chained backup of the event log, kept in the person's own cloud account.
///
/// The cloud holds ciphertext files. The key is random, made on the phone, and kept in the
/// platform key store. Losing the key and every phone means losing the backup. By design there
/// is no reset and no copy of the key anywhere else.
class BackupService {
  BackupService({
    required this.repo,
    required this.providerFor,
    required this.store,
    required this.keys,
    BackupCrypto? crypto,
    this.chunkSize = 200,
    this.maxRetries = 3,
  }) : crypto = crypto ?? const BackupCrypto();

  final EventRepository repo;
  final BackupProviderFactory providerFor;
  final BackupStore store;
  final BackupKeyStore keys;
  final BackupCrypto crypto;
  final int chunkSize;
  final int maxRetries;

  Future<bool> isEnabled() async => await keys.read() != null && await store.readProvider() != null;

  Future<BackupProviderKind?> provider() => store.readProvider();

  /// The key as grouped text, for the "Your backup key" screen. Null when backup is off.
  Future<String?> keyText() async {
    final k = await keys.read();
    return k == null ? null : BackupKeyCodec.encode(k);
  }

  Future<bool> keySaved() => store.readKeySaved();
  Future<void> markKeySaved() => store.writeKeySaved(true);

  /// Signs in with the provider (a permission sheet may show) and looks for a backup. Changes
  /// nothing.
  Future<BackupLookup> find(BackupProviderKind kind) async {
    try {
      final p = await providerFor(kind, interactive: true);
      final names = await p.list();
      return names.any((n) => BackupCrypto.chunkIndex(n) != null) ? BackupLookup.found : BackupLookup.none;
    } on BackupAuthLost {
      return BackupLookup.authNeeded;
    } catch (_) {
      return BackupLookup.offline;
    }
  }

  /// First phone: signs in with the provider, refuses if a backup is already there (restore
  /// it instead), makes the key, claims the active marker, then uploads the history.
  Future<BackupEnable> enable(BackupProviderKind kind) async {
    final BackupProvider p;
    try {
      p = await providerFor(kind, interactive: true);
    } on BackupAuthLost {
      return BackupEnable.authNeeded;
    }
    try {
      final names = await p.list();
      if (names.any((n) => BackupCrypto.chunkIndex(n) != null)) return BackupEnable.alreadyExists;
    } on BackupAuthLost {
      return BackupEnable.authNeeded;
    } catch (_) {
      return BackupEnable.offline;
    }
    final key = BackupCrypto.newKey();
    await store.clear();
    await keys.write(key);
    await store.writeProvider(kind);
    await store.writeState(BackupState());
    try {
      await _claim(p, key);
    } catch (_) {
      // Offline: claimed again at the first sync.
    }
    await sync(); // best effort, retried later if it fails
    return BackupEnable.ok;
  }

  /// New phone: signs in, reads the key text (checksummed), and pulls everything. A wrong key
  /// leaves the phone as it was. The caller reloads the store afterwards.
  Future<BackupRestore> restore(BackupProviderKind kind, String keyText) async {
    final key = BackupKeyCodec.decode(keyText);
    if (key == null) return BackupRestore.badKey;
    final BackupProvider p;
    try {
      p = await providerFor(kind, interactive: true);
    } on BackupAuthLost {
      return BackupRestore.authNeeded;
    }
    final List<String> names;
    try {
      names = await p.list();
    } on BackupAuthLost {
      return BackupRestore.authNeeded;
    } catch (_) {
      return BackupRestore.offline;
    }
    if (!names.any((n) => BackupCrypto.chunkIndex(n) != null)) return BackupRestore.noBackup;
    final state = BackupState();
    try {
      await _pull(p, key, state);
    } on BackupCorrupt catch (e) {
      return e.index == 0 && state.chunkCount == 0 ? BackupRestore.wrongKey : BackupRestore.corrupt;
    } catch (_) {
      return BackupRestore.offline;
    }
    // A hole in the chain (chunk 4 and 6 but no 5) means files are missing: do not accept a
    // partial history as if it were the whole.
    if (names.any((n) {
      final i = BackupCrypto.chunkIndex(n);
      return i != null && i > state.chunkCount;
    })) {
      return BackupRestore.corrupt;
    }
    await keys.write(key);
    await store.writeProvider(kind);
    await store.writeState(state);
    await store.writeDisplaced(false);
    await store.writeKeySaved(true); // they typed it, so they have it
    try {
      await _claim(p, key);
    } catch (_) {
      // claimed again at the next sync
    }
    return BackupRestore.ok;
  }

  /// Pull what other phones uploaded, then push what only this phone has. A conflict (another
  /// phone wrote the next chunk first) pulls again and retries.
  Future<BackupResult> sync() async {
    final key = await keys.read();
    final kind = await store.readProvider();
    if (key == null || kind == null) return const BackupResult(error: 'backup not enabled');
    final BackupProvider p;
    try {
      p = await providerFor(kind, interactive: false);
    } catch (e) {
      return BackupResult(error: e);
    }
    final state = await store.readState();
    var pulled = 0;
    var pushed = 0;
    try {
      if (!await _isActive(p, key)) {
        await store.writeDisplaced(true);
        return const BackupResult(error: BackupDisplaced());
      }
      for (var attempt = 0; attempt <= maxRetries; attempt++) {
        pulled += await _pull(p, key, state);
        try {
          pushed += await _push(p, key, state);
          await store.writeState(state);
          return BackupResult(pulled: pulled, pushed: pushed);
        } on BackupConflict {
          await store.writeState(state);
        }
      }
      return BackupResult(pulled: pulled, pushed: pushed, error: const BackupConflict());
    } catch (e) {
      await store.writeState(state);
      return BackupResult(pulled: pulled, pushed: pushed, error: e);
    }
  }

  /// "Use this phone": takes the active marker back from the other phone and syncs.
  Future<BackupResult> useThisPhone() async {
    final key = await keys.read();
    final kind = await store.readProvider();
    if (key == null || kind == null) return const BackupResult(error: 'backup not enabled');
    try {
      final p = await providerFor(kind, interactive: true);
      await _claim(p, key);
      await store.writeDisplaced(false);
    } catch (e) {
      return BackupResult(error: e);
    }
    return sync();
  }

  /// True when a sync noticed another phone is the active one.
  Future<bool> wasDisplaced() => store.readDisplaced();

  /// The last upload before this phone is erased. Events carry unique ids, so merging is safe
  /// even when another phone is the active one: this only appends chunks and never touches the
  /// marker. [FinalUpload.offline]: could not reach the cloud, worth trying again.
  /// [FinalUpload.refused]: the key no longer opens the backup, retrying will not help.
  Future<FinalUpload> finalUpload() async {
    final key = await keys.read();
    final kind = await store.readProvider();
    if (key == null || kind == null) return FinalUpload.nothingToDo;
    final BackupProvider p;
    try {
      p = await providerFor(kind, interactive: false);
    } catch (_) {
      return FinalUpload.offline;
    }
    final state = await store.readState();
    try {
      for (var attempt = 0; attempt <= maxRetries; attempt++) {
        await _pull(p, key, state);
        try {
          final pushed = await _push(p, key, state);
          await store.writeState(state);
          return pushed == 0 ? FinalUpload.nothingToDo : FinalUpload.done;
        } on BackupConflict {
          await store.writeState(state);
        }
      }
      return FinalUpload.offline;
    } on BackupCorrupt {
      return FinalUpload.refused;
    } catch (_) {
      return FinalUpload.offline;
    }
  }

  /// Removes every backup file from the cloud and the key from this phone. Local events stay.
  /// Throws when the cloud cannot be reached, so the caller can say so and nothing is lost.
  Future<void> deleteBackup() async {
    final kind = await store.readProvider();
    if (kind != null) {
      final p = await providerFor(kind, interactive: true);
      for (final n in await p.list()) {
        await p.delete(n);
      }
    }
    await forgetLocal();
  }

  /// Forget the key and the backup state on this phone only (log out, erase local data). The
  /// cloud copy is not touched.
  Future<void> forgetLocal() async {
    await keys.clear();
    await store.clear();
  }

  // ---- internals ---------------------------------------------------------------

  Future<void> _claim(BackupProvider p, List<int> key) async {
    final device = await store.deviceId();
    await p.write(BackupCrypto.markerName, await crypto.sealMarker(key, device), overwrite: true);
  }

  /// True when no marker exists yet (it is then claimed) or the marker names this phone.
  Future<bool> _isActive(BackupProvider p, List<int> key) async {
    final device = await store.deviceId();
    final m = await p.read(BackupCrypto.markerName);
    if (m == null) {
      await _claim(p, key);
      return true;
    }
    final who = await crypto.openMarker(key, m);
    if (who == device) {
      await store.writeDisplaced(false);
      return true;
    }
    return false;
  }

  Future<int> _pull(BackupProvider p, List<int> key, BackupState state) async {
    final names = (await p.list()).toSet();
    var count = 0;
    while (names.contains(BackupCrypto.chunkName(state.chunkCount))) {
      final index = state.chunkCount;
      final env = await p.read(BackupCrypto.chunkName(index));
      if (env == null) break; // deleted between list and read: next sync
      final plain = await crypto.open(key, env, state.chainHash, index);
      final events = [
        for (final j in BackupCrypto.decode(plain)) AppEvent.fromJson(j),
      ];
      await repo.appendAll(events);
      for (final e in events) {
        state.uploadedIds.add(e.id);
      }
      state.chainHash = BackupCrypto.chainHash(state.chainHash, env);
      state.chunkCount = index + 1;
      count += events.length;
    }
    return count;
  }

  Future<int> _push(BackupProvider p, List<int> key, BackupState state) async {
    final all = await repo.loadAll();
    final pending = [for (final e in all) if (!state.uploadedIds.contains(e.id)) e];
    var pushed = 0;
    for (var i = 0; i < pending.length; i += chunkSize) {
      final batch = pending.sublist(i, i + chunkSize > pending.length ? pending.length : i + chunkSize);
      final plain = BackupCrypto.encode([for (final e in batch) e.toJson()]);
      final index = state.chunkCount;
      final env = await crypto.seal(key, plain, state.chainHash, index);
      try {
        await p.write(BackupCrypto.chunkName(index), env);
      } on BackupNameTaken {
        throw const BackupConflict();
      }
      state.chainHash = BackupCrypto.chainHash(state.chainHash, env);
      state.chunkCount = index + 1;
      for (final e in batch) {
        state.uploadedIds.add(e.id);
      }
      pushed += batch.length;
    }
    return pushed;
  }
}
