/// Every fact in the app is an event. State is replayed from the log
/// (see projection.dart), never stored as truth.
enum EventType {
  accountCreated,
  accountDeleted,
  scheduleStarted,
  schedulePaused,
  scheduleResumed,
  scheduleStopped,
  scheduleEdited,
  doseTaken,
  doseSkipped,
  slotMissed,
  exposureLogged,
  missionPlanned,
  missionPreDoseTaken,
  missionStepTaken,
  missionOffPlan,
  supplyUpdated,
  hivTestDone,
  clinicVisit,
  moodCheckedIn,
  learningCardRead,
  purchaseMade,
  giftOpened,
  memoryWritten,
  chatSent,
  consentChanged,
  settingChanged,

  /// Takes back an earlier entry (a mistaken HIV test or pill pickup). The old event
  /// stays in the log; this one points at it with [AppEvent.replaces], and replay skips both.
  entryRemoved,

  /// "That helped" or "Not helpful" on an Advisor answer. Only the yes or no is kept:
  /// no question, no answer, no text.
  adviceRated,
}

/// Lets sharing be selective later. Journal never goes to the Advisor by default.
enum EventTag { clinical, game, journal }

enum InputMode { tap, text, voice }

/// Replay order: when it happened, then when it was recorded, then id.
int compareEvents(AppEvent a, AppEvent b) {
  final o = a.occurredAt.compareTo(b.occurredAt);
  if (o != 0) return o;
  final r = a.recordedAt.compareTo(b.recordedAt);
  if (r != 0) return r;
  return a.id.compareTo(b.id);
}

class AppEvent {
  AppEvent({
    required this.id,
    required this.type,
    required this.tag,
    required this.occurredAt,
    required this.recordedAt,
    this.input = InputMode.tap,
    this.payload = const <String, Object?>{},
    this.replaces,
    this.schemaVersion = 1,
    String? tzName,
    int? tzOffsetMinutes,
  })  : tzName = tzName ?? occurredAt.timeZoneName,
        tzOffsetMinutes = tzOffsetMinutes ?? occurredAt.timeZoneOffset.inMinutes;

  final String id; // time-ordered, unique
  final EventType type;
  final EventTag tag;
  final DateTime occurredAt;
  final DateTime recordedAt;
  final InputMode input;
  final Map<String, Object?> payload;
  final String? replaces; // edits are new events pointing at the old one
  final int schemaVersion;

  /// Instants are absolute. The zone the user was in is kept for audit.
  final String tzName;
  final int tzOffsetMinutes;

  T? get<T>(String key) => payload[key] as T?;

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        'tag': tag.name,
        'occurredAt': occurredAt.toUtc().toIso8601String(),
        'recordedAt': recordedAt.toUtc().toIso8601String(),
        'tzName': tzName,
        'tzOffsetMinutes': tzOffsetMinutes,
        'input': input.name,
        'payload': payload,
        'replaces': replaces,
        'schemaVersion': schemaVersion,
      };

  factory AppEvent.fromJson(Map<String, Object?> j) => AppEvent(
        id: j['id']! as String,
        type: EventType.values.byName(j['type']! as String),
        tag: EventTag.values.byName(j['tag']! as String),
        occurredAt: DateTime.parse(j['occurredAt']! as String).toLocal(),
        recordedAt: DateTime.parse(j['recordedAt']! as String).toLocal(),
        tzName: j['tzName'] as String?,
        tzOffsetMinutes: j['tzOffsetMinutes'] as int?,
        input: InputMode.values.byName(j['input']! as String),
        payload: Map<String, Object?>.from(j['payload']! as Map),
        replaces: j['replaces'] as String?,
        schemaVersion: (j['schemaVersion'] as int?) ?? 1,
      );
}

/// Ids of events that were taken back. Replay and the history lists leave these out.
/// Only the kinds in [removableTypes] can be taken back, and taking back a removal does nothing.
Set<String> removedIds(Iterable<AppEvent> log) {
  final byId = <String, AppEvent>{for (final e in log) e.id: e};
  final out = <String>{};
  for (final e in log) {
    if (e.type != EventType.entryRemoved) continue;
    final target = byId[e.replaces];
    if (target != null && isRemovable(target)) out.add(target.id);
  }
  return out;
}

const removableTypes = {EventType.hivTestDone, EventType.supplyUpdated};

/// A pickup (not a plain recount) or an HIV test.
bool isRemovable(AppEvent e) =>
    e.type == EventType.hivTestDone ||
    (e.type == EventType.supplyUpdated && (e.get<int>('added') ?? 0) > 0);

/// Default tag per type.
EventTag defaultTag(EventType t) {
  switch (t) {
    case EventType.moodCheckedIn:
    case EventType.memoryWritten:
    case EventType.chatSent:
    case EventType.adviceRated:
      return EventTag.journal;
    case EventType.learningCardRead:
    case EventType.purchaseMade:
    case EventType.giftOpened:
      return EventTag.game;
    default:
      return EventTag.clinical;
  }
}
