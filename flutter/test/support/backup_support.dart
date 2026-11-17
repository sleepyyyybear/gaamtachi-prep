import 'package:gaamtachi/data/backup/backup_provider.dart';
import 'package:gaamtachi/data/backup/backup_service.dart';
import 'package:gaamtachi/data/backup/backup_state.dart';
import 'package:gaamtachi/data/event_repository.dart';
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

/// One phone: its own event log, key store and backup state, with a shared "cloud" (the
/// in-memory provider). Two phones with the same cloud are two phones of one person.
class Phone {
  Phone(this.cloud, {this.chunkSize = 200})
      : repo = InMemoryEventRepository(),
        store = InMemoryBackupStore(),
        keys = InMemoryBackupKeyStore() {
    service = BackupService(
      repo: repo,
      providerFor: (kind, {required interactive}) async => cloud,
      store: store,
      keys: keys,
      chunkSize: chunkSize,
    );
  }
  final InMemoryBackupProvider cloud;
  final int chunkSize;
  final InMemoryEventRepository repo;
  final InMemoryBackupStore store;
  final InMemoryBackupKeyStore keys;
  late final BackupService service;

  Future<void> log(String id, [int minute = 0]) => repo.append(doseEvent(id, minute));
  Future<List<String>> ids() async => [for (final e in await repo.loadAll()) e.id]..sort();
}
