import 'dart:convert';

import '../domain/clinical_config.dart';
import '../domain/clinical_timeline.dart';
import '../security/signed_envelope.dart';
import 'clinic_directory_service.dart';

enum ConfigRefresh { updated, unchanged, rejected, failed, skipped }

/// Keeps the clinical settings up to date from signed files, and never worse:
///
///  - The file must carry a valid signature from a trusted key, be meant for
///    clinical settings, and not be expired.
///  - Its publication number must be higher than any accepted before (no going back).
///  - Every number must be present, in range and in a sensible order, and the
///    file must name who reviewed it.
///  - It starts to apply at the moment the phone received it (or later, if the
///    file says so), never earlier, so no past dose is judged again.
///
/// Anything else is ignored and the settings stay as they were. Until a key is
/// configured nothing is ever accepted: the built-in settings stay in force.
class ClinicalConfigService {
  ClinicalConfigService({
    required this.cache,
    required this.source,
    required this.verifier,
    required ClinicalConfig baseline,
    this.refreshEvery = const Duration(days: 7),
    this.maxEntries = 100,
  }) : timeline = ClinicalTimeline(baseline);

  static const String type = 'clinical-config';

  final ClinicCache cache;
  final ClinicSource source;
  final SignedEnvelope verifier;
  final Duration refreshEvery;
  final int maxEntries;

  ClinicalTimeline timeline;
  DateTime? _lastTry;

  final List<_Stored> _stored = [];

  /// Reads back what was accepted before. Each file is checked again, so a
  /// file edited on disk is simply ignored.
  Future<ClinicalTimeline> load(DateTime now) async {
    final base = timeline.baseline;
    final entries = <ConfigEntry>[];
    _stored.clear();
    try {
      final raw = await cache.read();
      if (raw != null) {
        final root = jsonDecode(raw);
        for (final item in (root as Map)['entries'] as List) {
          try {
            final m = item as Map;
            final envelope = m['envelope'] as String;
            final from = DateTime.parse(m['from'] as String);
            final p = await verifier.open(envelope, expectedType: type, now: now, checkExpiry: false);
            final cfg = ClinicalConfigData.fromData(p.data, number: p.version);
            entries.add(ConfigEntry(p.version, from, cfg));
            _stored.add(_Stored(p.version, from, envelope));
          } catch (_) {
            // skip this one
          }
        }
      }
    } catch (_) {
      // damaged cache: start from the built-in settings
    }
    timeline = ClinicalTimeline(base, entries);
    return timeline;
  }

  bool due(DateTime now) => _lastTry == null || now.difference(_lastTry!) >= refreshEvery;

  Future<ConfigRefresh> refresh(DateTime now, {bool online = true, bool force = false}) async {
    if (!online) return ConfigRefresh.skipped;
    if (!force && !due(now)) return ConfigRefresh.skipped;
    _lastTry = now;

    final String body;
    try {
      body = await source.fetch();
    } catch (_) {
      return ConfigRefresh.failed;
    }

    final SignedPayload payload;
    final ClinicalConfig cfg;
    try {
      payload = await verifier.open(body, expectedType: type, now: now);
      cfg = ClinicalConfigData.fromData(payload.data, number: payload.version);
    } on SignatureError {
      return ConfigRefresh.rejected;
    } on ClinicalConfigError {
      return ConfigRefresh.rejected;
    }

    final latest = timeline.latestNumber;
    if (payload.version < latest) return ConfigRefresh.rejected;
    if (payload.version == latest) return ConfigRefresh.unchanged;

    // Never earlier than now, and never earlier than the entry before it.
    var effective = payload.effectiveFrom ?? now;
    effective = effective.toLocal();
    if (effective.isBefore(now)) effective = now;
    final last = timeline.latestEffectiveFrom;
    if (last != null && effective.isBefore(last)) effective = last;

    timeline = timeline.plus(ConfigEntry(payload.version, effective, cfg));
    _stored.add(_Stored(payload.version, effective, body));
    if (_stored.length > maxEntries) _stored.removeRange(0, _stored.length - maxEntries);
    try {
      await cache.write(jsonEncode({
        'entries': [
          for (final s in _stored) {'from': s.from.toUtc().toIso8601String(), 'envelope': s.envelope}
        ],
      }));
    } catch (_) {
      // Could not save: still in force this session, fetched again next time.
    }
    return ConfigRefresh.updated;
  }
}

class _Stored {
  _Stored(this.number, this.from, this.envelope);
  final int number;
  final DateTime from;
  final String envelope;
}
