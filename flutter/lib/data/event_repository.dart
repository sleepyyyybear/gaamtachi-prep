import 'dart:convert';

import '../domain/events.dart';

/// Append-only store of events. Events are never updated or deleted, except
/// when the user erases local data ([clear]).
///
/// Production: [SqlCipherEventRepository]. Tests and the demo: the in-memory one.
abstract class EventRepository {
  /// All events in replay order (see [compareEvents]).
  Future<List<AppEvent>> loadAll();

  /// Idempotent by event id, so a restore or a second device can merge safely.
  Future<void> append(AppEvent e);

  /// Idempotent by event id. Used by backup restore and merge.
  Future<void> appendAll(Iterable<AppEvent> events);

  /// Erase all local events (account deletion / "erase data on this phone").
  Future<void> clear();

  Future<void> close();
}

class InMemoryEventRepository implements EventRepository {
  final Map<String, AppEvent> _events = <String, AppEvent>{};

  @override
  Future<List<AppEvent>> loadAll() async {
    final list = _events.values.toList()..sort(compareEvents);
    return list;
  }

  @override
  Future<void> append(AppEvent e) async => _events.putIfAbsent(e.id, () => e);

  @override
  Future<void> appendAll(Iterable<AppEvent> events) async {
    for (final e in events) {
      _events.putIfAbsent(e.id, () => e);
    }
  }

  @override
  Future<void> clear() async => _events.clear();

  @override
  Future<void> close() async {}

  String exportJson() => jsonEncode(_events.values.map((e) => e.toJson()).toList());
}
