import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../domain/events.dart';
import 'event_repository.dart';
import 'key_vault.dart';

/// Encrypted, append-only event log on SQLCipher.
///
/// - The key comes from [KeyVault] (platform keystore, not in device backups).
/// - Rows are inserted with ON CONFLICT IGNORE by id, so restore and merge are idempotent.
/// - Triggers refuse UPDATE and DELETE. [clear] drops the delete trigger inside a
///   transaction, then puts it back.
/// - Ordering uses integer microseconds so it never depends on string formats.
class SqlCipherEventRepository implements EventRepository {
  SqlCipherEventRepository._(this._db);
  final Database _db;

  static const int schemaVersion = 1;
  static const String fileName = 'gaamtachi_events.db';

  static Future<SqlCipherEventRepository> open(KeyVault vault, {String? path}) async {
    final key = await vault.getOrCreateKey();
    final dbPath = path ?? p.join(await getDatabasesPath(), fileName);
    final db = await openDatabase(
      dbPath,
      password: sqlCipherRawKey(key),
      version: schemaVersion,
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA secure_delete = ON');
        } catch (_) {}
      },
      onCreate: (db, version) async {
        await _migrate(db, 0, version);
      },
      onUpgrade: (db, from, to) async {
        await _migrate(db, from, to);
      },
    );
    return SqlCipherEventRepository._(db);
  }

  /// Add one case per schema version. Never edit an old case.
  static Future<void> _migrate(Database db, int from, int to) async {
    for (var v = from + 1; v <= to; v++) {
      switch (v) {
        case 1:
          await db.execute('''
            CREATE TABLE events (
              id TEXT PRIMARY KEY,
              type TEXT NOT NULL,
              tag TEXT NOT NULL,
              occurred_us INTEGER NOT NULL,
              recorded_us INTEGER NOT NULL,
              tz_name TEXT NOT NULL,
              tz_offset_min INTEGER NOT NULL,
              input TEXT NOT NULL,
              payload TEXT NOT NULL,
              replaces TEXT,
              schema_version INTEGER NOT NULL
            )''');
          await db.execute(
              'CREATE INDEX events_order ON events(occurred_us, recorded_us, id)');
          await db.execute('CREATE INDEX events_type ON events(type)');
          await db.execute(_noUpdate);
          await db.execute(_noDelete);
          break;
      }
    }
  }

  static const String _noUpdate = '''
    CREATE TRIGGER events_no_update BEFORE UPDATE ON events
    BEGIN SELECT RAISE(ABORT, 'events are append-only'); END''';
  static const String _noDelete = '''
    CREATE TRIGGER events_no_delete BEFORE DELETE ON events
    BEGIN SELECT RAISE(ABORT, 'events are append-only'); END''';

  static Map<String, Object?> _row(AppEvent e) => {
        'id': e.id,
        'type': e.type.name,
        'tag': e.tag.name,
        'occurred_us': e.occurredAt.microsecondsSinceEpoch,
        'recorded_us': e.recordedAt.microsecondsSinceEpoch,
        'tz_name': e.tzName,
        'tz_offset_min': e.tzOffsetMinutes,
        'input': e.input.name,
        'payload': jsonEncode(e.payload),
        'replaces': e.replaces,
        'schema_version': e.schemaVersion,
      };

  static AppEvent _event(Map<String, Object?> r) => AppEvent(
        id: r['id']! as String,
        type: EventType.values.byName(r['type']! as String),
        tag: EventTag.values.byName(r['tag']! as String),
        occurredAt: DateTime.fromMicrosecondsSinceEpoch(r['occurred_us']! as int),
        recordedAt: DateTime.fromMicrosecondsSinceEpoch(r['recorded_us']! as int),
        tzName: r['tz_name']! as String,
        tzOffsetMinutes: r['tz_offset_min']! as int,
        input: InputMode.values.byName(r['input']! as String),
        payload: Map<String, Object?>.from(jsonDecode(r['payload']! as String) as Map),
        replaces: r['replaces'] as String?,
        schemaVersion: r['schema_version']! as int,
      );

  @override
  Future<List<AppEvent>> loadAll() async {
    final rows = await _db.query('events', orderBy: 'occurred_us, recorded_us, id');
    return [for (final r in rows) _event(r)];
  }

  @override
  Future<void> append(AppEvent e) => _db.insert('events', _row(e),
      conflictAlgorithm: ConflictAlgorithm.ignore);

  @override
  Future<void> appendAll(Iterable<AppEvent> events) async {
    final batch = _db.batch();
    for (final e in events) {
      batch.insert('events', _row(e), conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> clear() async {
    await _db.transaction((txn) async {
      await txn.execute('DROP TRIGGER events_no_delete');
      await txn.delete('events');
      await txn.execute(_noDelete);
    });
    await _db.execute('VACUUM'); // with secure_delete, pages are overwritten
  }

  @override
  Future<void> close() => _db.close();
}
