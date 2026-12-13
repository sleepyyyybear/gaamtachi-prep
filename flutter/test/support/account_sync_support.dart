import 'package:gaamtachi/domain/events.dart';

AppEvent doseEvent(String id, int minute) {
  final t = DateTime(2026, 10, 23, 20, minute);
  return AppEvent(
    id: id,
    type: EventType.doseTaken,
    tag: defaultTag(EventType.doseTaken),
    occurredAt: t,
    recordedAt: t,
    payload: {'due': t.toIso8601String(), 'note': 'secret-note-$id'},
  );
}
