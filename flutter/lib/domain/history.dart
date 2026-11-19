import 'clinical_timeline.dart';
import 'events.dart';

/// One line in a history list.
class HistoryItem {
  const HistoryItem(this.date, {this.pills, this.id = ''});
  final DateTime date;

  /// The event this line comes from, so it can be taken back.
  final String id;

  /// For a pill pickup: how many were added.
  final int? pills;
}

/// Lists built from the event log. Nothing is stored separately: the log is the truth.
class History {
  const History._();

  static DateTime? _ymd(String? v) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(v ?? '');
    if (m == null) return null;
    final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    return d.month == int.parse(m[2]!) ? d : null;
  }

  static List<HistoryItem> _newestFirst(List<(HistoryItem, DateTime)> rows) {
    rows.sort((a, b) {
      final c = b.$1.date.compareTo(a.$1.date);
      return c != 0 ? c : b.$2.compareTo(a.$2);
    });
    return [for (final r in rows) r.$1];
  }

  /// HIV tests, newest first. A test logged for an earlier day shows on that day.
  static List<HistoryItem> tests(Iterable<AppEvent> log) {
    final gone = removedIds(log);
    return _newestFirst([
      for (final e in log)
        if (e.type == EventType.hivTestDone && !gone.contains(e.id))
          (HistoryItem(_ymd(e.get<String>('date')) ?? DateTime(e.occurredAt.year, e.occurredAt.month, e.occurredAt.day),
              id: e.id),
              e.recordedAt),
    ]);
  }

  /// Consent changes, newest first. Only the scope and the answer are in the log.
  static List<ConsentLine> consents(Iterable<AppEvent> log) {
    final rows = [
      for (final e in log.toList().reversed)
        if (e.type == EventType.consentChanged)
          ConsentLine(e.occurredAt, e.get<String>('scope') ?? '', e.get<bool>('value') ?? false),
    ];
    rows.sort((a, b) => b.at.compareTo(a.at));
    return rows;
  }

  /// Pill pickups, newest first.
  static List<HistoryItem> pickups(Iterable<AppEvent> log) {
    final gone = removedIds(log);
    return _newestFirst([
      for (final e in log)
        if (e.type == EventType.supplyUpdated && (e.get<int>('added') ?? 0) > 0 && !gone.contains(e.id))
          (HistoryItem(DateTime(e.occurredAt.year, e.occurredAt.month, e.occurredAt.day),
              pills: e.get<int>('added'), id: e.id),
              e.recordedAt),
    ]);
  }
}

/// One consent change from the log.
class ConsentLine {
  const ConsentLine(this.at, this.scope, this.agreed);
  final DateTime at;
  final String scope; // backup | advisor | humanReview
  final bool agreed;
}

/// One step on the journey list.
class JourneyStep {
  const JourneyStep(this.days, this.freeze, this.status, [this.daysLeft = 0]);
  final int days;
  final bool freeze; // the gift includes a streak freeze
  final JourneyStatus status;
  final int daysLeft;
}

enum JourneyStatus { done, ready, ahead }

/// What the app can say about the clinical settings in force.
class ConfigInfo {
  const ConfigInfo({
    required this.version,
    required this.source,
    required this.reviewedBy,
    required this.reviewedOn,
    required this.builtIn,
    this.startedOn,
    this.next,
    this.nextStarts,
  });

  final String version;
  final String source;
  final String reviewedBy;
  final String reviewedOn;

  /// True for the settings the app ships with: they carry placeholder reviewer text
  /// and have not been signed off by a clinician.
  final bool builtIn;

  /// When the settings in force began on this phone (null for the built-in ones).
  final DateTime? startedOn;

  /// A newer set that is accepted but has not started yet.
  final String? next;
  final DateTime? nextStarts;

  static ConfigInfo of(ClinicalTimeline timeline, DateTime now) {
    final c = timeline.at(now);
    ConfigEntry? current;
    ConfigEntry? upcoming;
    for (final e in timeline.entries) {
      if (!e.effectiveFrom.isAfter(now)) {
        current = e;
      } else {
        upcoming ??= e;
      }
    }
    return ConfigInfo(
      version: c.version,
      source: c.source,
      reviewedBy: c.reviewedBy,
      reviewedOn: c.reviewedOn,
      builtIn: current == null,
      startedOn: current?.effectiveFrom,
      next: upcoming?.config.version,
      nextStarts: upcoming?.effectiveFrom,
    );
  }
}
