import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/event_repository.dart';
import 'package:gaamtachi/data/key_vault.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/store/app_store.dart';

AppEvent ev(String id, DateTime at, {DateTime? rec}) => AppEvent(
  id: id,
  type: EventType.doseTaken,
  tag: defaultTag(EventType.doseTaken),
  occurredAt: at,
  recordedAt: rec ?? at,
);

void main() {
  group('event json', () {
    test('round trip keeps instants and zone', () {
      final e = ev('a', DateTime(2026, 10, 23, 20, 2));
      final back = AppEvent.fromJson(e.toJson());
      expect(back.occurredAt.isAtSameMomentAs(e.occurredAt), isTrue);
      expect(back.tzOffsetMinutes, e.tzOffsetMinutes);
      expect(back.tzName, e.tzName);
    });
  });

  group('in-memory repository', () {
    test('append is idempotent by id', () async {
      final r = InMemoryEventRepository();
      final e = ev('a', DateTime(2026, 10, 23, 20));
      await r.append(e);
      await r.append(e);
      await r.appendAll([e, ev('b', DateTime(2026, 10, 24, 20))]);
      expect((await r.loadAll()).length, 2);
    });

    test('loads in replay order: occurred, recorded, id', () async {
      final r = InMemoryEventRepository();
      final t = DateTime(2026, 10, 23, 20);
      await r.appendAll([
        ev('c', t.add(const Duration(hours: 1))),
        ev('b', t, rec: t.add(const Duration(minutes: 5))),
        ev('a', t),
      ]);
      expect((await r.loadAll()).map((e) => e.id).toList(), ['a', 'b', 'c']);
    });

    test('clear erases everything', () async {
      final r = InMemoryEventRepository();
      await r.append(ev('a', DateTime(2026, 10, 23, 20)));
      await r.clear();
      expect(await r.loadAll(), isEmpty);
    });
  });

  group('store persistence', () {
    test(
      'actions are written in order and hydrate rebuilds the same state',
      () async {
        final repo = InMemoryEventRepository();
        final a = AppStore(repo: repo); // demo seed, in memory only
        a.logDose();
        await a.flush();
        // The seed is not persisted, only new actions are.
        final stored = await repo.loadAll();
        expect(stored.length, 1);
        expect(stored.single.type, EventType.doseTaken);

        final b = AppStore(repo: repo, seedDemo: false);
        await b.hydrate();
        expect(b.log.length, 1);
      },
    );

    test(
      'appearance setting is restored from persisted setting events',
      () async {
        final repo = InMemoryEventRepository();
        final a = AppStore(repo: repo, seedDemo: false);
        a.setAppearanceMode(AppearanceMode.dark);
        await a.flush();

        final b = AppStore(repo: repo, seedDemo: false);
        await b.hydrate();

        expect(b.appearanceMode, AppearanceMode.dark);
      },
    );

    test('deleteAccount clears the repository', () async {
      final repo = InMemoryEventRepository();
      final s = AppStore(repo: repo);
      s.logDose();
      s.deleteAccount();
      await s.flush();
      expect(await repo.loadAll(), isEmpty);
    });
  });

  group('key vault', () {
    test('key is 32 bytes and stable until deleted', () async {
      final v = InMemoryKeyVault();
      final k1 = await v.getOrCreateKey();
      expect(k1.length, 32);
      expect(await v.getOrCreateKey(), k1);
      await v.deleteKey();
      expect(await v.getOrCreateKey(), isNot(k1));
    });

    test('sqlcipher raw key is x-quoted hex, 64 chars', () {
      final s = sqlCipherRawKey(List<int>.filled(32, 0xab));
      expect(s, startsWith("x'"));
      expect(s.length, 2 + 64 + 1);
    });
  });
}
