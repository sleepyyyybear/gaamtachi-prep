import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/data/backup/backend_backup_sync.dart';
import 'package:gaamtachi/data/backup/backend_backup_state.dart';
import 'package:gaamtachi/data/event_repository.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/auth/advisor_session.dart';
import 'package:gaamtachi/services/auth/identity.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/account_widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/account_sync_support.dart';

void main() {
  setUp(() => L10n.lang = AppLang.en);

  testWidgets(
    'sign-in waits for backend restore and routes returning users home',
    (tester) async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final methods = <String>[];
      final backupPullStarted = Completer<void>();
      final finishBackupPull = Completer<void>();
      final remoteEvents = [
        settingEvent('restored-species', 'petSpecies', 'cat'),
        settingEvent('restored-name', 'petName', 'Luna'),
        settingEvent('restored-language', 'language', 'en'),
        settingEvent('restored-theme', 'themeMode', 'dark'),
      ];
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
              'events': remoteEvents.map((event) => event.toJson()).toList(),
              'nextCursor': 'cursor-remote',
              'hasMore': false,
            });
          }
          fail('Restored remote events should not be uploaded again');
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

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            R.home: (_) => const Text('restored home'),
            R.companion: (_) => const Text('first-run companion'),
          },
          home: StoreScope(store: store, child: const WLogin()),
        ),
      );
      await tester.tap(find.byType(OutlinedButton));
      await backupPullStarted.future;
      await tester.pump();

      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.text('restored home'), findsNothing);
      expect(find.text('first-run companion'), findsNothing);

      finishBackupPull.complete();
      await tester.pumpAndSettle();
      await store.backendBackup!.waitForIdle();

      expect(methods, ['POST', 'GET']);
      expect(store.companionChosen, isTrue);
      expect(store.petSpecies.name, 'cat');
      expect(store.petName, 'Luna');
      expect(store.lang.name, 'en');
      expect(store.appearanceMode.name, 'dark');
      expect(find.text('restored home'), findsOneWidget);
      expect(find.text('first-run companion'), findsNothing);
      expect(store.log.map((event) => event.id), [
        'restored-language',
        'restored-name',
        'restored-species',
        'restored-theme',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'sync uploads missed-dose events generated while restoring history',
    () async {
      final repo = InMemoryEventRepository();
      final state = InMemoryBackendBackupStateStore();
      final remoteSchedule = AppEvent(
        id: 'restored-schedule',
        type: EventType.scheduleStarted,
        tag: EventTag.clinical,
        occurredAt: DateTime(2026, 10, 20, 20),
        recordedAt: DateTime(2026, 10, 20, 20),
        payload: {
          'regimen': 'daily',
          'hour': 20,
          'minute': 0,
          'pills': 30,
          'nickname': 'medicine',
        },
      );
      var getCalls = 0;
      final uploaded = <Map<String, dynamic>>[];
      final sessionStore = InMemorySessionStore();
      await sessionStore.write(
        AdvisorSessionData(
          'gs1.restore-missed',
          DateTime.now().add(const Duration(hours: 1)),
          IdentityKind.google,
        ),
      );
      final session = AdvisorSession(
        baseUrl: Uri.parse('https://advisor.test'),
        identities: const {},
        store: sessionStore,
        client: MockClient((request) async {
          if (request.method == 'GET') {
            getCalls++;
            return jsonResponse(200, {
              'events': getCalls == 1 ? [remoteSchedule.toJson()] : [],
              'nextCursor': 'cursor-1',
              'hasMore': false,
            });
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          uploaded.addAll(
            (body['events'] as List).cast<Map<String, dynamic>>(),
          );
          return jsonResponse(200, {
            'accepted': (body['events'] as List).length,
            'duplicates': 0,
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
        clock: () => DateTime(2026, 10, 23, 23),
      );
      addTearDown(store.dispose);

      final outcome = await store.logOut();
      await store.flush();

      expect(outcome, LogOutOutcome.done);
      expect(
        uploaded.map((event) => event['type']),
        contains(EventType.slotMissed.name),
      );
      expect(await repo.loadAll(), isEmpty);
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
    'failed sign-in restore shows a notice and retries in the background',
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

      expect(result.choice, StartChoice.failed);
      expect(result.message, isNotNull);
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

AppEvent settingEvent(String id, String key, Object value) {
  final at = DateTime.utc(2026, 1, 1);
  return AppEvent(
    id: id,
    type: EventType.settingChanged,
    tag: EventTag.clinical,
    occurredAt: at,
    recordedAt: at,
    payload: {'key': key, 'value': value},
  );
}
