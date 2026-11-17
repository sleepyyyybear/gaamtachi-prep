import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/events.dart';
import 'event_repository.dart';
import 'key_vault.dart';

/// The event log for the browser build: one encrypted entry per event in the browser's own
/// storage (localStorage under the hood).
///
/// What this protects, and what it does not. Each event is sealed with AES-256-GCM, with the
/// event's id bound in, so the stored text is not readable and one entry cannot be swapped for
/// another. But the key lives in the same browser profile (see [SecureKeyVault], which on the
/// web keeps it in browser storage too), so this stops a casual look at the stored data and
/// nothing more: anyone who can use this browser profile can read it. The phone app's
/// SQLCipher log with a keystore key is the stronger place to keep a record. The web build is
/// for trying the app and for people who accept that trade-off.
///
/// Append-only like the others: an id that already exists is never overwritten.
class WebEventRepository implements EventRepository {
  WebEventRepository._(this._prefs, this._key);

  final SharedPreferences _prefs;
  final SecretKey _key;
  static final AesGcm _aes = AesGcm.with256bits();
  static const String prefix = 'gx.ev.';

  static Future<WebEventRepository> open(KeyVault vault, {SharedPreferences? prefs}) async {
    final key = await vault.getOrCreateKey();
    return WebEventRepository._(prefs ?? await SharedPreferences.getInstance(), SecretKey(key));
  }

  Iterable<String> get _keys => _prefs.getKeys().where((k) => k.startsWith(prefix));

  Future<String> _seal(AppEvent e) async {
    final box = await _aes.encrypt(
      utf8.encode(jsonEncode(e.toJson())),
      secretKey: _key,
      aad: utf8.encode(e.id),
    );
    return base64Encode(box.concatenation());
  }

  Future<AppEvent?> _open(String id, String stored) async {
    try {
      final box = SecretBox.fromConcatenation(base64Decode(stored), nonceLength: 12, macLength: 16);
      final clear = await _aes.decrypt(box, secretKey: _key, aad: utf8.encode(id));
      return AppEvent.fromJson(Map<String, Object?>.from(jsonDecode(utf8.decode(clear)) as Map));
    } catch (_) {
      return null; // a damaged or foreign entry is skipped, never shown
    }
  }

  @override
  Future<List<AppEvent>> loadAll() async {
    final out = <AppEvent>[];
    for (final k in _keys.toList()) {
      final v = _prefs.getString(k);
      if (v == null) continue;
      final e = await _open(k.substring(prefix.length), v);
      if (e != null) out.add(e);
    }
    out.sort(compareEvents);
    return out;
  }

  @override
  Future<void> append(AppEvent e) async {
    final k = '$prefix${e.id}';
    if (_prefs.containsKey(k)) return;
    await _prefs.setString(k, await _seal(e));
  }

  @override
  Future<void> appendAll(Iterable<AppEvent> events) async {
    for (final e in events) {
      await append(e);
    }
  }

  @override
  Future<void> clear() async {
    for (final k in _keys.toList()) {
      await _prefs.remove(k);
    }
  }

  @override
  Future<void> close() async {}
}
