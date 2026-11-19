import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/domain/history.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

final now = DateTime(2026, 10, 23, 20, 5);

AppStore store() {
  final s = AppStore(seedDemo: false, start: now);
  s.drafts
    ..['pills'] = '12'
    ..['testReminder'] = '1';
  s.startEvent();
  return s;
}

void main() {
  group('taking back a pill pickup', () {
    test('the count goes back and the old event stays in the log', () {
      final s = store();
      s.drafts['addPills'] = '30';
      s.addPills();
      expect(s.p.pillsLeft, 42);
      final id = s.pickupHistory.single.id;
      expect(s.removeEntry(id), isTrue);
      expect(s.p.pillsLeft, 12);
      expect(s.pickupHistory, isEmpty);
      expect(s.log.where((e) => e.id == id), hasLength(1)); // never edited or deleted
      final r = s.log.last;
      expect(r.type, EventType.entryRemoved);
      expect(r.replaces, id);
    });

    test('the preview says what the count would be, without changing anything', () {
      final s = store();
      s.drafts['addPills'] = '30';
      s.addPills();
      final id = s.pickupHistory.single.id;
      final logLen = s.log.length;
      expect(s.pillsAfterRemoving(id), 12);
      expect(s.p.pillsLeft, 42);
      expect(s.log.length, logLen);
    });

    test('only the chosen pickup is taken back', () {
      final s = store();
      s.drafts['addPills'] = '10';
      s.addPills();
      s.drafts['addPills'] = '5';
      s.addPills();
      final five = s.pickupHistory.firstWhere((i) => i.pills == 5);
      s.removeEntry(five.id);
      expect(s.p.pillsLeft, 22);
      expect(s.pickupHistory.single.pills, 10);
    });

    test('the count never goes below zero', () {
      final s = store();
      s.drafts['addPills'] = '1';
      s.addPills();
      final id = s.pickupHistory.single.id;
      expect(s.pillsAfterRemoving(id), greaterThanOrEqualTo(0));
    });
  });

  group('taking back an HIV test', () {
    test('the reminder clock goes back to the earlier test', () {
      final s = store();
      s.drafts['testDate'] = '2026-09-01';
      s.drafts['testReminder'] = '1';
      s.saveTest();
      s.drafts['testDate'] = '2026-10-20';
      s.drafts['testReminder'] = '1';
      s.saveTest();
      expect(s.p.lastTestAt!.month, 10);
      final newest = s.testHistory.first.id;
      s.removeEntry(newest);
      expect(s.p.lastTestAt!.month, 9);
      expect(s.testHistory, hasLength(1));
    });

    test('with no test left there is none logged', () {
      final s = store();
      s.drafts['testDate'] = '2026-10-20';
      s.saveTest();
      s.removeEntry(s.testHistory.single.id);
      expect(s.p.lastTestAt, isNull);
      expect(s.lastTestText, 'none logged yet');
    });
  });

  group('rules', () {
    test('taking back twice does nothing the second time', () {
      final s = store();
      s.drafts['testDate'] = '2026-10-20';
      s.saveTest();
      final id = s.testHistory.single.id;
      expect(s.removeEntry(id), isTrue);
      final n = s.log.length;
      expect(s.removeEntry(id), isFalse);
      expect(s.log.length, n);
    });

    test('other kinds of entry, unknown ids and removals cannot be taken back', () {
      final s = store();
      expect(s.removeEntry('nope'), isFalse);
      final started = s.log.firstWhere((e) => e.type == EventType.scheduleStarted);
      expect(s.removeEntry(started.id), isFalse);
      s.drafts['testDate'] = '2026-10-20';
      s.saveTest();
      s.removeEntry(s.testHistory.single.id);
      final removal = s.log.last;
      expect(s.removeEntry(removal.id), isFalse);
    });

    test('a recount is not a pickup and cannot be taken back', () {
      final recount = AppEvent(
          id: 'r', type: EventType.supplyUpdated, tag: EventTag.clinical, occurredAt: now, recordedAt: now,
          payload: {'pills': 9});
      expect(isRemovable(recount), isFalse);
    });

    test('a removal pointing at a missing or wrong event is ignored in replay', () {
      final bad = AppEvent(
          id: 'z', type: EventType.entryRemoved, tag: EventTag.clinical, occurredAt: now, recordedAt: now,
          replaces: 'missing');
      expect(removedIds([bad]), isEmpty);
    });

    test('it survives a restart: the log replays the same way', () {
      final s = store();
      s.drafts['addPills'] = '30';
      s.addPills();
      s.removeEntry(s.pickupHistory.single.id);
      final again = History.pickups(s.log);
      expect(again, isEmpty);
    });

    test('the removal holds no personal text', () {
      final s = store();
      s.drafts['testDate'] = '2026-10-20';
      s.saveTest();
      s.removeEntry(s.testHistory.single.id);
      expect(s.log.last.payload, isEmpty);
    });
  });

  group('history screen', () {
    testWidgets('asks first, then takes the test back', (t) async {
      final s = store();
      s.drafts['testDate'] = '2026-10-20';
      s.saveTest();
      await t.pumpWidget(StoreScope(
        store: s,
        child: const LangScope(
          lang: AppLang.en,
          child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WMyData()))),
        ),
      ));
      await t.tap(find.text('Take back').first);
      await t.pump();
      expect(find.text('Take this back? It will no longer count.'), findsOneWidget);
      await t.tap(find.text('Keep it'));
      await t.pump();
      expect(s.testHistory, hasLength(1));
      await t.tap(find.text('Take back').first);
      await t.pump();
      await t.tap(find.text('Yes, take back'));
      await t.pump();
      expect(s.testHistory, isEmpty);
    });
  });
}
