import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/backup/backend_backup_sync.dart';
import 'package:gaamtachi/data/backup/backend_backup_state.dart';
import 'package:gaamtachi/data/event_repository.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/account_sync_support.dart';

void main() {
  group('BackendBackupSync', () {
    test(
      'pulls and merges remote history before pushing local-only events',
      () async {
        final repo = InMemoryEventRepository();
        await repo.append(doseEvent('local-event', 1));
        final state = InMemoryBackendBackupStateStore();
        final remote = doseEvent('remote-event', 2).toJson();
        final requests = <http.Request>[];
        var sawRemoteBeforePush = false;
        final session = await activeSession((request) async {
          requests.add(request);
          if (request.method == 'GET') {
            return response(200, {
              'events': [remote],
              'nextCursor': 'opaque-cursor-1',
              'hasMore': false,
            });
          }
          expect(request.method, 'PUT');
          expect(request.headers['authorization'], 'Bearer session-token');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final events = (body['events'] as List).cast<Map<String, dynamic>>();
          expect(events.map((event) => event['id']), ['local-event']);
          sawRemoteBeforePush = (await repo.loadAll()).any(
            (event) => event.id == 'remote-event',
          );
          return response(200, {'accepted': 1, 'duplicates': 0});
        });
        final sync = BackendBackupSync(
          repo: repo,
          session: session,
          stateStore: state,
        );

        final result = await sync.sync(
          beforePush: () async {
            expect(
              (await repo.loadAll()).map((event) => event.id),
              contains('remote-event'),
            );
          },
        );

        expect(result.ok, isTrue);
        expect(result.pulled, 1);
        expect(result.pushed, 1);
        expect(sawRemoteBeforePush, isTrue);
        expect(requests.map((request) => request.method), ['GET', 'PUT']);
        expect(requests.first.url.queryParameters, {'limit': '32'});
        expect(
          requests.every(
            (request) =>
                request.headers['authorization'] == 'Bearer session-token',
          ),
          isTrue,
        );
        final checkpoint = await state.read();
        expect(checkpoint.pullCursor, 'opaque-cursor-1');
        expect(checkpoint.uploadedIds, {'remote-event', 'local-event'});
        expect(await repo.loadAll(), hasLength(2));
      },
    );

    test(
      'backs up and restores every event type with all event fields',
      () async {
        final occurredAt = DateTime.utc(2026, 1, 1);
        final events = List.generate(EventType.values.length, (index) {
          final type = EventType.values[index];
          return AppEvent(
            id: 'event-${type.name}',
            type: type,
            tag: EventTag.values[index % EventTag.values.length],
            occurredAt: occurredAt.add(Duration(seconds: index)),
            recordedAt: occurredAt.add(
              Duration(seconds: index, milliseconds: 1),
            ),
            input: InputMode.values[index % InputMode.values.length],
            payload: type == EventType.chatSent
                ? {
                    'recordType': 'message',
                    'channel': 'ai',
                    'who': 'me',
                    'text': 'A raw private chat message',
                  }
                : {
                    'kind': type.name,
                    'details': {
                      'index': index,
                      'values': [true, null, 'preserved'],
                    },
                  },
            replaces: type == EventType.entryRemoved ? 'replaced-event' : null,
            schemaVersion: 2,
            tzName: 'Test/Zone',
            tzOffsetMinutes: -300,
          );
        });
        events.add(
          AppEvent(
            id: 'voice-recording-chunk',
            type: EventType.chatSent,
            tag: defaultTag(EventType.chatSent),
            occurredAt: occurredAt.add(const Duration(days: 1)),
            recordedAt: occurredAt.add(const Duration(days: 1)),
            input: InputMode.voice,
            payload: {
              'recordType': 'voiceAudioChunk',
              'recordingId': 'voice-recording',
              'channel': 'pet',
              'mimeType': 'audio/mp4',
              'chunkIndex': 0,
              'chunkCount': 1,
              'data': base64Encode(
                List<int>.generate(2048, (index) => index & 0xff),
              ),
            },
          ),
        );
        final expected = events.map((event) => event.toJson()).toList();
        final api = _BackupApi();
        final localRepo = InMemoryEventRepository();
        await localRepo.appendAll(events);
        final uploadSession = await activeSession(api.handle);
        final uploadSync = BackendBackupSync(
          repo: localRepo,
          session: uploadSession,
          stateStore: InMemoryBackendBackupStateStore(),
        );

        final uploaded = await uploadSync.sync();

        expect(uploaded.ok, isTrue);
        expect(uploaded.pushed, events.length);
        expect(api.events, expected);

        final restoredRepo = InMemoryEventRepository();
        final restoreSession = await activeSession(api.handle);
        final restoreSync = BackendBackupSync(
          repo: restoredRepo,
          session: restoreSession,
          stateStore: InMemoryBackendBackupStateStore(),
        );

        final restored = await restoreSync.sync();

        expect(restored.ok, isTrue);
        expect(restored.pulled, events.length);
        expect(
          (await restoredRepo.loadAll())
              .map((event) => event.toJson())
              .toList(),
          expected,
        );
      },
    );

    test(
      'keeps pull cursor after merge and retries an ambiguously completed upload',
      () async {
        final repo = InMemoryEventRepository();
        await repo.append(doseEvent('local-event', 1));
        final state = InMemoryBackendBackupStateStore();
        final remote = doseEvent('remote-event', 2).toJson();
        var putCalls = 0;
        final session = await activeSession((request) async {
          if (request.method == 'GET') {
            final after = request.url.queryParameters['after'];
            if (after == null) {
              return response(200, {
                'events': [remote],
                'nextCursor': 'cursor-1',
                'hasMore': false,
              });
            }
            expect(after, 'cursor-1');
            return response(200, {
              'events': [],
              'nextCursor': 'cursor-1',
              'hasMore': false,
            });
          }
          putCalls++;
          if (putCalls == 1) {
            return response(
              503,
              {},
            ); // server may have committed before disconnecting
          }
          return response(200, {'accepted': 0, 'duplicates': 1});
        });
        final sync = BackendBackupSync(
          repo: repo,
          session: session,
          stateStore: state,
        );

        final first = await sync.sync();
        expect(first.ok, isFalse);
        expect(first.pulled, 1);
        expect((await state.read()).pullCursor, 'cursor-1');
        expect((await state.read()).uploadedIds, {'remote-event'});

        final retry = await sync.sync();
        expect(retry.ok, isTrue);
        expect(retry.duplicates, 1);
        expect(putCalls, 2);
        expect((await state.read()).uploadedIds, {
          'remote-event',
          'local-event',
        });
      },
    );

    test('does not advance cursor if local merge fails', () async {
      final repo = _FailOnceRepository();
      final state = InMemoryBackendBackupStateStore();
      final remote = doseEvent('remote-event', 2).toJson();
      var getCalls = 0;
      final session = await activeSession((request) async {
        expect(request.method, 'GET');
        getCalls++;
        return response(200, {
          'events': [remote],
          'nextCursor': 'cursor-1',
          'hasMore': false,
        });
      });
      final sync = BackendBackupSync(
        repo: repo,
        session: session,
        stateStore: state,
      );

      final first = await sync.sync();
      expect(first.ok, isFalse);
      expect((await state.read()).pullCursor, isNull);

      final retry = await sync.sync();
      expect(retry.ok, isTrue);
      expect(getCalls, 2);
      expect((await state.read()).pullCursor, 'cursor-1');
      expect((await repo.loadAll()).map((event) => event.id), ['remote-event']);
    });

    test('coalesces overlapping sync calls in one client', () async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final requestStarted = Completer<void>();
      final releaseResponse = Completer<http.Response>();
      var getCalls = 0;
      final session = await activeSession((request) async {
        expect(request.method, 'GET');
        getCalls++;
        requestStarted.complete();
        return releaseResponse.future;
      });
      final sync = BackendBackupSync(
        repo: repo,
        session: session,
        stateStore: state,
      );

      final first = sync.sync();
      final second = sync.sync();
      await requestStarted.future;
      expect(getCalls, 1);
      releaseResponse.complete(
        response(200, {
          'events': [],
          'nextCursor': 'cursor-0',
          'hasMore': false,
        }),
      );

      final results = await Future.wait([first, second]);

      expect(results.every((result) => result.ok), isTrue);
      expect(getCalls, 1);
    });

    test('two device instances converge on the shared event set', () async {
      final api = _BackupApi();
      final repoA = InMemoryEventRepository();
      final repoB = InMemoryEventRepository();
      await repoA.append(doseEvent('shared-event', 1));
      await repoA.append(doseEvent('device-a-event', 2));
      await repoB.append(doseEvent('shared-event', 1));
      await repoB.append(doseEvent('device-b-event', 3));
      final stateA = InMemoryBackendBackupStateStore();
      final stateB = InMemoryBackendBackupStateStore();
      final sessionA = await activeSession(api.handle, token: 'device-a-token');
      final sessionB = await activeSession(api.handle, token: 'device-b-token');
      final syncA = BackendBackupSync(
        repo: repoA,
        session: sessionA,
        stateStore: stateA,
      );
      final syncB = BackendBackupSync(
        repo: repoB,
        session: sessionB,
        stateStore: stateB,
      );

      final firstRound = await Future.wait([syncA.sync(), syncB.sync()]);
      expect(firstRound.every((result) => result.ok), isTrue);
      await Future.wait([syncA.sync(), syncB.sync()]);

      expect((await repoA.loadAll()).map((event) => event.id).toSet(), {
        'shared-event',
        'device-a-event',
        'device-b-event',
      });
      expect((await repoB.loadAll()).map((event) => event.id).toSet(), {
        'shared-event',
        'device-a-event',
        'device-b-event',
      });
      expect(api.events, hasLength(3));
    });
  });
}

Future<AdvisorSession> activeSession(
  Future<http.Response> Function(http.Request) handler, {
  String token = 'session-token',
}) async {
  final store = InMemorySessionStore();
  await store.write(
    AdvisorSessionData(
      token,
      DateTime.now().add(const Duration(days: 1)),
      IdentityKind.google,
    ),
  );
  return AdvisorSession(
    baseUrl: Uri.parse('https://advisor.test'),
    identities: const {},
    store: store,
    client: MockClient(handler),
  );
}

http.Response response(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

class _FailOnceRepository extends InMemoryEventRepository {
  bool _fail = true;

  @override
  Future<void> appendAll(Iterable<AppEvent> events) async {
    if (_fail) {
      _fail = false;
      throw StateError('simulated local merge failure');
    }
    await super.appendAll(events);
  }
}

class _BackupRecord {
  _BackupRecord(this.cursor, this.event);

  final int cursor;
  final Map<String, dynamic> event;
}

class _BackupApi {
  final List<_BackupRecord> _records = [];
  int _cursor = 0;

  List<Map<String, dynamic>> get events => [
    for (final record in _records) record.event,
  ];

  Future<http.Response> handle(http.Request request) async {
    if (request.method == 'GET') {
      await Future<void>.delayed(Duration.zero);
      final after =
          int.tryParse(request.url.queryParameters['after'] ?? '') ?? 0;
      final limit = int.parse(request.url.queryParameters['limit']!);
      final page = _records
          .where((record) => record.cursor > after)
          .take(limit + 1)
          .toList();
      final hasMore = page.length > limit;
      if (hasMore) page.removeLast();
      return response(200, {
        'events': page.map((record) => record.event).toList(),
        'nextCursor': '${page.isEmpty ? after : page.last.cursor}',
        'hasMore': hasMore,
      });
    }
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    var accepted = 0;
    var duplicates = 0;
    for (final raw in payload['events'] as List) {
      final event = Map<String, dynamic>.from(raw as Map);
      final existing = _records.where(
        (record) => record.event['id'] == event['id'],
      );
      if (existing.isNotEmpty) {
        if (jsonEncode(existing.first.event) != jsonEncode(event)) {
          return response(409, {});
        }
        duplicates++;
      } else {
        _cursor++;
        _records.add(_BackupRecord(_cursor, event));
        accepted++;
      }
    }
    return response(200, {'accepted': accepted, 'duplicates': duplicates});
  }
}
