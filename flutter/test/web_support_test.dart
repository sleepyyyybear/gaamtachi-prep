import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/data/key_vault.dart';
import 'package:gaamtachi/data/web_event_repository.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/ui/web_frame.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppEvent ev(String id, DateTime at) => AppEvent(
      id: id,
      type: EventType.doseTaken,
      tag: defaultTag(EventType.doseTaken),
      occurredAt: at,
      recordedAt: at,
      payload: const {'note': 'private words'},
    );

void main() {
  group('the browser event log', () {
    late SharedPreferences prefs;
    late InMemoryKeyVault vault;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      vault = InMemoryKeyVault();
    });

    test('keeps events across a reload, in replay order', () async {
      final t = DateTime(2026, 10, 23, 20);
      final a = await WebEventRepository.open(vault, prefs: prefs);
      await a.appendAll([ev('c', t.add(const Duration(hours: 2))), ev('a', t), ev('b', t.add(const Duration(hours: 1)))]);
      final b = await WebEventRepository.open(vault, prefs: prefs); // same key, same storage
      expect((await b.loadAll()).map((e) => e.id), ['a', 'b', 'c']);
    });

    test('append is idempotent by id and never overwrites', () async {
      final r = await WebEventRepository.open(vault, prefs: prefs);
      await r.append(ev('a', DateTime(2026, 10, 23, 20)));
      await r.append(AppEvent(
        id: 'a',
        type: EventType.doseTaken,
        tag: defaultTag(EventType.doseTaken),
        occurredAt: DateTime(2026, 10, 24),
        recordedAt: DateTime(2026, 10, 24),
        payload: const {'note': 'changed'},
      ));
      final all = await r.loadAll();
      expect(all.length, 1);
      expect(all.single.payload['note'], 'private words');
    });

    test('what is stored is not readable text', () async {
      final r = await WebEventRepository.open(vault, prefs: prefs);
      await r.append(ev('a', DateTime(2026, 10, 23, 20)));
      final stored = prefs.getKeys().map(prefs.getString).join();
      expect(stored, isNotEmpty);
      expect(stored.contains('private words'), isFalse);
      expect(stored.contains('doseTaken'), isFalse);
    });

    test('a different key cannot read it, and damaged entries are skipped', () async {
      final r = await WebEventRepository.open(vault, prefs: prefs);
      await r.append(ev('a', DateTime(2026, 10, 23, 20)));
      final other = await WebEventRepository.open(InMemoryKeyVault(), prefs: prefs);
      expect(await other.loadAll(), isEmpty);
      await prefs.setString('${WebEventRepository.prefix}zzz', 'not base64 !!');
      expect((await r.loadAll()).map((e) => e.id), ['a']);
    });

    test('an entry moved under another id is refused', () async {
      final r = await WebEventRepository.open(vault, prefs: prefs);
      await r.append(ev('a', DateTime(2026, 10, 23, 20)));
      final sealed = prefs.getString('${WebEventRepository.prefix}a')!;
      await prefs.setString('${WebEventRepository.prefix}b', sealed);
      expect((await r.loadAll()).map((e) => e.id), ['a']);
    });

    test('clear erases the events and nothing else', () async {
      await prefs.setString('other', 'keep');
      final r = await WebEventRepository.open(vault, prefs: prefs);
      await r.append(ev('a', DateTime(2026, 10, 23, 20)));
      await r.clear();
      expect(await r.loadAll(), isEmpty);
      expect(prefs.getString('other'), 'keep');
    });
  });

  group('the phone-width frame', () {
    Widget host(double width, {bool enabled = true}) => MediaQuery(
          data: MediaQueryData(size: Size(width, 900)),
          child: MaterialApp(
            home: WWebFrame(enabled: enabled, child: Builder(builder: (c) => Text('w=${MediaQuery.of(c).size.width.round()}'))),
          ),
        );

    testWidgets('a wide window gets a phone-width column', (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(1400));
      expect(find.text('w=${WWebFrame.maxWidth.round()}'), findsOneWidget);
    });

    testWidgets('a phone-sized window is left alone', (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(390));
      expect(find.text('w=390'), findsOneWidget);
    });

    testWidgets('off (the phone app) it never changes anything', (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(1400, enabled: false));
      expect(find.text('w=1400'), findsOneWidget);
    });
  });
}
