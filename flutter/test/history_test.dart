import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/clinical_config.dart';
import 'package:gaamtachi/domain/clinical_timeline.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/history.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

final t0 = DateTime(2026, 10, 23, 20, 5);

AppEvent ev(EventType type, DateTime at, [Map<String, Object?> payload = const {}, DateTime? recorded]) => AppEvent(
    id: '${at.microsecondsSinceEpoch}-${type.name}',
    type: type,
    tag: EventTag.clinical,
    occurredAt: at,
    recordedAt: recorded ?? at,
    payload: payload);

AppStore store() {
  final s = AppStore(seedDemo: false, start: t0);
  s.drafts
    ..['pills'] = '12'
    ..['testReminder'] = '1';
  s.startEvent();
  return s;
}

Widget host(AppStore s) => StoreScope(
    store: s, child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: LangScope(lang: L10n.lang, child: const WMyData())))));

void main() {
  setUp(() => L10n.lang = AppLang.en);

  group('lists', () {
    test('tests: newest first, by the day they were for', () {
      final log = [
        ev(EventType.hivTestDone, DateTime(2026, 9, 1, 12), {'date': '2026-09-01'}),
        ev(EventType.hivTestDone, DateTime(2026, 10, 23, 20), {'date': '2026-10-13'}), // logged later for an earlier day
        ev(EventType.hivTestDone, DateTime(2026, 10, 5, 9)), // no date in payload: use when it was logged
        ev(EventType.doseTaken, DateTime(2026, 10, 6), {'due': '2026-10-06T20:00:00'}),
      ];
      expect(History.tests(log).map((i) => i.date).toList(),
          [DateTime(2026, 10, 13), DateTime(2026, 10, 5), DateTime(2026, 9, 1)]);
    });

    test('a bad date in the payload falls back to the logged day', () {
      final log = [ev(EventType.hivTestDone, DateTime(2026, 10, 5, 9), {'date': '2026-02-31'})];
      expect(History.tests(log).single.date, DateTime(2026, 10, 5));
    });

    test('pickups: only real additions, newest first, with counts', () {
      final log = [
        ev(EventType.supplyUpdated, DateTime(2026, 9, 1), {'added': 30, 'total': 30}),
        ev(EventType.supplyUpdated, DateTime(2026, 10, 2), {'added': 10, 'total': 25}),
        ev(EventType.supplyUpdated, DateTime(2026, 10, 3), {'pills': 50}), // old absolute update: not a pickup
        ev(EventType.supplyUpdated, DateTime(2026, 10, 4), {'added': 0}),
      ];
      final p = History.pickups(log);
      expect(p.map((i) => i.pills).toList(), [10, 30]);
      expect(p.first.date, DateTime(2026, 10, 2));
    });

    test('empty log, empty lists', () {
      expect(History.tests(const []), isEmpty);
      expect(History.pickups(const []), isEmpty);
    });
  });

  group('settings in force', () {
    test('built-in until a signed set has started', () {
      final info = ConfigInfo.of(ClinicalTimeline(const ClinicalConfig()), t0);
      expect(info.builtIn, isTrue);
      expect(info.startedOn, isNull);
      expect(info.next, isNull);
    });

    test('an accepted set shows its details; a later one shows as next', () {
      const base = ClinicalConfig();
      final tl = ClinicalTimeline(base, [
        ConfigEntry(1, DateTime(2026, 10, 1), ClinicalConfig(version: 'v1', source: 'Guideline A', reviewedBy: 'Dr A', reviewedOn: '2026-09-30')),
        ConfigEntry(2, DateTime(2026, 11, 1), ClinicalConfig(version: 'v2', source: 'Guideline B', reviewedBy: 'Dr B', reviewedOn: '2026-10-20')),
      ]);
      final now = ConfigInfo.of(tl, t0);
      expect(now.builtIn, isFalse);
      expect(now.version, 'v1');
      expect(now.source, 'Guideline A');
      expect(now.reviewedBy, 'Dr A');
      expect(now.startedOn, DateTime(2026, 10, 1));
      expect(now.next, 'v2');
      expect(now.nextStarts, DateTime(2026, 11, 1));
      final later = ConfigInfo.of(tl, DateTime(2026, 11, 2));
      expect(later.version, 'v2');
      expect(later.next, isNull);
      final before = ConfigInfo.of(tl, DateTime(2026, 9, 1));
      expect(before.builtIn, isTrue);
      expect(before.next, 'v1');
    });
  });

  group('store', () {
    test('reads the log after a test and a pickup', () {
      final s = store();
      s.beginLogTest();
      s.drafts['testDate'] = '2026-10-13';
      s.saveTest();
      s.beginAddPills();
      s.drafts['addPills'] = '20';
      s.addPills();
      expect(s.testHistory.single.date, DateTime(2026, 10, 13));
      expect(s.pickupHistory.single.pills, 20);
    });

    test('dates carry the year, in the local way', () {
      final s = store();
      expect(s.formatDateY(DateTime(2026, 10, 13)), 'Oct 13, 2026');
      s.setLanguage(AppLang.vi);
      expect(s.formatDateY(DateTime(2026, 10, 13)), '13 thg 10, 2026');
    });
  });

  group('screen', () {
    testWidgets('empty state', (t) async {
      await t.pumpWidget(host(store()));
      expect(find.text('Built-in settings'), findsOneWidget);
      expect(find.text('No tests logged yet.'), findsOneWidget);
      expect(find.text('No pickups logged yet.'), findsOneWidget);
      expect(find.text('Built-in list'), findsOneWidget);
    });

    testWidgets('shows what was logged', (t) async {
      final s = store();
      s.beginLogTest();
      s.saveTest();
      s.beginAddPills();
      s.drafts['addPills'] = '20';
      s.addPills();
      await t.pumpWidget(host(s));
      expect(find.text('Oct 23, 2026'), findsOneWidget);
      expect(find.text('Oct 23, 2026 · +20 pills'), findsOneWidget);
      expect(find.text('No tests logged yet.'), findsNothing);
    });

    testWidgets('Vietnamese', (t) async {
      final s = store()..setLanguage(AppLang.vi);
      await t.pumpWidget(host(s));
      expect(find.text('Cài đặt có sẵn trong ứng dụng'), findsOneWidget);
      expect(find.text('Chưa ghi lần xét nghiệm nào.'), findsOneWidget);
    });

    testWidgets('only ten are listed, with a count of the rest', (t) async {
      final s = store();
      for (var i = 0; i < 12; i++) {
        s.beginLogTest();
        s.drafts['testDate'] = '2026-${(i % 9) + 1 < 10 ? '0${(i % 9) + 1}' : '${(i % 9) + 1}'}-${10 + i}';
        s.saveTest();
      }
      await t.pumpWidget(host(s));
      expect(find.text('and 2 earlier'), findsOneWidget);
    });
  });
}
