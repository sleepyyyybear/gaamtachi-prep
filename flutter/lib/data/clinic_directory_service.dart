import 'dart:convert';
import 'dart:io' show HttpException;

import 'package:http/http.dart' as http;

import '../content/clinics_seed.dart';
import '../domain/clinic.dart';
import '../security/signed_envelope.dart';

/// Where the last good list is kept on the phone.
abstract class ClinicCache {
  Future<String?> read();
  Future<void> write(String json);
  Future<void> clear();
}

class InMemoryClinicCache implements ClinicCache {
  String? _v;
  @override
  Future<String?> read() async => _v;
  @override
  Future<void> write(String json) async => _v = json;
  @override
  Future<void> clear() async => _v = null;
}

/// Fetches the published list.
abstract class ClinicSource {
  Future<String> fetch();
}

/// Plain GET of one fixed URL. No account token, no cookies, no query, no
/// location. Every phone sends the same request.
class HttpClinicSource implements ClinicSource {
  HttpClinicSource(this.url, {http.Client? client, this.timeout = const Duration(seconds: 15)})
      : _http = client ?? http.Client();
  final Uri url;
  final http.Client _http;
  final Duration timeout;

  @override
  Future<String> fetch() async {
    final r = await _http.get(url, headers: const {'accept': 'application/json'}).timeout(timeout);
    if (r.statusCode != 200) throw HttpException('clinic list: ${r.statusCode}');
    return r.body;
  }
}

enum ClinicRefresh { updated, unchanged, rejected, failed, skipped }

/// Keeps the clinic list fresh without ever making it worse. The published file
/// is signed, so a changed server response (or a tampered cache) can never send
/// someone to a wrong number.
///
/// Load order is cache, then the built-in list. An update replaces the cache only
/// when the signature is valid, the file is meant for the clinic list, it parses
/// cleanly, and its version is higher. Until a trusted key is configured nothing
/// is accepted and the built-in list stays.
class ClinicDirectoryService {
  ClinicDirectoryService({
    required this.cache,
    required this.source,
    required this.verifier,
    this.refreshEvery = const Duration(days: 7),
  });

  static const String type = 'clinic-directory';

  final ClinicCache cache;
  final ClinicSource source;
  final SignedEnvelope verifier;
  final Duration refreshEvery;

  ClinicDirectory current = kSeedDirectory;
  DateTime? _lastTry;

  /// The signed file holds the list as `data`; its own version must match the
  /// signed version, so a valid signature on an old file cannot be relabelled.
  Future<ClinicDirectory> _open(String envelope, DateTime now, {required bool checkExpiry}) async {
    final p = await verifier.open(envelope, expectedType: type, now: now, checkExpiry: checkExpiry);
    final d = ClinicDirectory.parse(jsonEncode(p.data));
    if (d.version != p.version) throw const SignatureError('version does not match the signed version');
    return d;
  }

  /// Reads the cached list, checking its signature again. A damaged or altered
  /// cache is ignored, never fatal.
  Future<ClinicDirectory> load([DateTime? now]) async {
    try {
      final raw = await cache.read();
      if (raw != null) current = await _open(raw, now ?? DateTime.now(), checkExpiry: false);
    } catch (_) {
      current = kSeedDirectory;
    }
    return current;
  }

  bool due(DateTime now) =>
      _lastTry == null ? true : now.difference(_lastTry!) >= refreshEvery;

  /// Best effort. Safe to call often; it only goes to the network when due.
  Future<ClinicRefresh> refresh(DateTime now, {bool online = true, bool force = false}) async {
    if (!online) return ClinicRefresh.skipped;
    if (!force && !due(now)) return ClinicRefresh.skipped;
    _lastTry = now;
    final String body;
    try {
      body = await source.fetch();
    } catch (_) {
      return ClinicRefresh.failed;
    }
    final ClinicDirectory next;
    try {
      next = await _open(body, now, checkExpiry: true);
    } on SignatureError {
      return ClinicRefresh.rejected;
    } on ClinicDirectoryError {
      return ClinicRefresh.rejected;
    }
    if (next.version < current.version) return ClinicRefresh.rejected; // never go back
    if (next.version == current.version && !current.isPlaceholder) return ClinicRefresh.unchanged;
    try {
      await cache.write(body); // the signed file itself, checked again on every load
    } catch (_) {
      // Could not save. Still use it for this session.
    }
    current = next;
    return ClinicRefresh.updated;
  }
}
