import 'clinical_config.dart';
import 'clinical_engine.dart';

/// One published configuration and the moment it began to apply on this phone.
class ConfigEntry {
  const ConfigEntry(this.number, this.effectiveFrom, this.config);
  final int number;
  final DateTime effectiveFrom;
  final ClinicalConfig config;
}

/// Which clinical settings applied when. A new configuration governs doses from
/// its start time on; doses logged earlier keep the rules they were judged by.
/// Otherwise a published change could rewrite someone's streak after the fact.
class ClinicalTimeline {
  ClinicalTimeline(this.baseline, [Iterable<ConfigEntry> entries = const []])
      : entries = (entries.toList()
          ..sort((a, b) {
            final c = a.effectiveFrom.compareTo(b.effectiveFrom);
            return c != 0 ? c : a.number.compareTo(b.number);
          }));

  /// What the app ships with, used before any entry starts to apply.
  final ClinicalConfig baseline;
  final List<ConfigEntry> entries;

  ClinicalConfig at(DateTime t) {
    var c = baseline;
    for (final e in entries) {
      if (e.effectiveFrom.isAfter(t)) break;
      c = e.config;
    }
    return c;
  }

  ClinicalEngine engineAt(DateTime t) => ClinicalEngine(at(t));

  /// Highest publication number accepted so far (0 if none).
  int get latestNumber => entries.isEmpty ? 0 : entries.map((e) => e.number).reduce((a, b) => a > b ? a : b);

  DateTime? get latestEffectiveFrom => entries.isEmpty ? null : entries.last.effectiveFrom;

  ClinicalTimeline plus(ConfigEntry e) => ClinicalTimeline(baseline, [...entries, e]);
}
