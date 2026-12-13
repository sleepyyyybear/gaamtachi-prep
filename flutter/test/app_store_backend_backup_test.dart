import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/backup/backend_backup_sync.dart';
import 'package:gaamtachi/data/backup/backend_backup_state.dart';
import 'package:gaamtachi/data/event_repository.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/account_sync_support.dart';

void main() {
  test(
    'sign-in returns while backend pull is pending, then uploads new local history',
    () async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final methods = <String>[];
      final backupPullStarted = Completer<void>();
      final finishBackupPull = Completer<void>();
      final session = AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: {IdentityKind.google: FakeIdentity(IdentityKind.google)},
        store: InMemorySessionStore(),
        client: MockClient((request) async {
          methods.add(request.method);
          if (request.method == 'POST') {
            return jsonResponse(200, {
              'sessionToken': 'gs1.test',
              'expiresIn': 3600,
            });
          }
          if (request.method == 'GET') {
            backupPullStarted.complete();
            await finishBackupPull.future;
            return jsonResponse(200, {
              'events': [],
              'nextCursor': 'cursor-0',
              'hasMore': false,
            });
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final events = (body['events'] as List).cast<Map<String, dynamic>>();
          expect(events, hasLength(1));
          expect(events.single['type'], EventType.accountCreated.name);
          return jsonResponse(200, {'accepted': 1, 'duplicates': 0});
        }),
      );
      final store = AppStore(
        seedDemo: false,
        repo: repo,
        session: session,
        backendBackup: BackendBackupSync(
          repo: repo,
          session: session,
          stateStore: state,
        ),
      );
      addTearDown(store.dispose);

      final signIn = store.signInAtStart(IdentityKind.google);
      await backupPullStarted.future;
      StartResult? resultBeforePullCompleted;
      try {
        resultBeforePullCompleted = await Future.any<StartResult?>([
          signIn.then<StartResult?>((result) => result),
          Future<void>.delayed(
            const Duration(milliseconds: 100),
          ).then((_) => null),
        ]);
      } finally {
        if (!finishBackupPull.isCompleted) finishBackupPull.complete();
      }
      final result = await signIn;
      await store.backendBackup!.waitForIdle();

      expect(resultBeforePullCompleted, isNotNull);
      expect(result.choice, StartChoice.done);
      expect(methods, ['POST', 'GET', 'PUT']);
      expect((await repo.loadAll()).map((event) => event.type), [
        EventType.accountCreated,
      ]);
      expect((await state.read()).uploadedIds, {store.log.single.id});
    },
  );

  test(
    'a returning signed-in client merges remote history without registering again',
    () async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final sessionStore = InMemorySessionStore();
      await sessionStore.write(
        AdvisorSessionData(
          'gs1.returning',
          DateTime.now().add(const Duration(hours: 1)),
          IdentityKind.google,
        ),
      );
      final remote = doseEvent('restored-event', 4).toJson();
      final methods = <String>[];
      final session = AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: const {},
        store: sessionStore,
        client: MockClient((request) async {
          methods.add(request.method);
          expect(request.method, 'GET');
          return jsonResponse(200, {
            'events': [remote],
            'nextCursor': 'cursor-1',
            'hasMore': false,
          });
        }),
      );
      final store = AppStore(
        seedDemo: false,
        repo: repo,
        session: session,
        backendBackup: BackendBackupSync(
          repo: repo,
          session: session,
          stateStore: state,
        ),
      );
      addTearDown(store.dispose);

      final result = await store.syncBackendBackup(
        startNewHistoryIfEmpty: true,
      );

      expect(result?.ok, isTrue);
      expect(methods, ['GET']);
      expect(store.log.map((event) => event.id), ['restored-event']);
      expect((await state.read()).pullCursor, 'cursor-1');
      expect((await state.read()).uploadedIds, {'restored-event'});
    },
  );

  test(
    'failed background sync shows a notice and retries after sign-in',
    () async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final noticeShown = Completer<void>();
      final noticeCleared = Completer<void>();
      var sawNotice = false;
      var getCalls = 0;
      final session = AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: {IdentityKind.google: FakeIdentity(IdentityKind.google)},
        store: InMemorySessionStore(),
        client: MockClient((request) async {
          if (request.method == 'POST') {
            return jsonResponse(200, {
              'sessionToken': 'gs1.retry',
              'expiresIn': 3600,
            });
          }
          if (request.method == 'GET') {
            getCalls++;
            if (getCalls == 1) return jsonResponse(500, {});
            return jsonResponse(200, {
              'events': [],
              'nextCursor': 'cursor-0',
              'hasMore': false,
            });
          }
          return jsonResponse(200, {'accepted': 1, 'duplicates': 0});
        }),
      );
      final store = AppStore(
        seedDemo: false,
        repo: repo,
        session: session,
        backendBackup: BackendBackupSync(
          repo: repo,
          session: session,
          stateStore: state,
        ),
        backendBackupInterval: const Duration(milliseconds: 10),
      );
      store.addListener(() {
        if (store.backendBackupNotice != null) {
          sawNotice = true;
          if (!noticeShown.isCompleted) noticeShown.complete();
        } else if (sawNotice && !noticeCleared.isCompleted) {
          noticeCleared.complete();
        }
      });
      addTearDown(store.dispose);

      final result = await store.signInAtStart(IdentityKind.google);
      await noticeShown.future.timeout(const Duration(seconds: 1));

      expect(result.choice, StartChoice.done);
      expect(store.backendBackupNotice, isNotNull);

      await noticeCleared.future.timeout(const Duration(seconds: 1));
      await store.backendBackup!.waitForIdle();
      expect(getCalls, greaterThan(1));
      expect(store.backendBackupNotice, isNull);
    },
  );

  test(
    'syncs periodically while active and immediately after resuming',
    () async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final sessionStore = InMemorySessionStore();
      await sessionStore.write(
        AdvisorSessionData(
          'gs1.periodic',
          DateTime.now().add(const Duration(hours: 1)),
          IdentityKind.google,
        ),
      );
      var getCalls = 0;
      final session = AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: const {},
        store: sessionStore,
        client: MockClient((request) async {
          expect(request.method, 'GET');
          getCalls++;
          return jsonResponse(200, {
            'events': [],
            'nextCursor': 'cursor-0',
            'hasMore': false,
          });
        }),
      );
      final store = AppStore(
        seedDemo: false,
        repo: repo,
        session: session,
        backendBackup: BackendBackupSync(
          repo: repo,
          session: session,
          stateStore: state,
        ),
        backendBackupInterval: const Duration(milliseconds: 10),
      );
      addTearDown(store.dispose);

      await store.syncBackendBackup();
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(getCalls, greaterThan(1));

      store.onLeftApp();
      final pausedCalls = getCalls;
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(getCalls, pausedCalls);

      store.onBackInApp();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(getCalls, greaterThan(pausedCalls));
    },
  );
}

http.Response jsonResponse(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);
