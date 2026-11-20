import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/ui/star_game.dart';

void main() {
  group('rules', () {
    test('a star appears after the spawn time and falls', () {
      final f = StarField(random: Random(1));
      f.step(0.5);
      expect(f.stars, isEmpty);
      f.step(0.7);
      expect(f.stars, hasLength(1));
      final y = f.stars.first.y;
      f.step(0.5);
      expect(f.stars.first.y, greaterThan(y));
    });

    test('Gaâmtachi catches a star that falls on him, once', () {
      final f = StarField(random: Random(1));
      f.stars.add(Star(0.5, 0.7, 0.3));
      f.moveBong(0.5);
      for (var i = 0; i < 40; i++) {
        f.step(0.02);
      }
      expect(f.caught, 1);
      expect(f.stars.where((s) => s.x == 0.5), isEmpty);
    });

    test('a star that falls beside him is just gone, with no penalty', () {
      final f = StarField(random: Random(1), spawnEvery: 1000);
      f.stars.add(Star(0.1, 0.0, 0.5));
      f.moveBong(0.9);
      for (var i = 0; i < 400; i++) {
        f.step(0.01);
      }
      expect(f.caught, 0);
      expect(f.stars, isEmpty);
    });

    test('bong stays on screen', () {
      final f = StarField();
      f.moveBong(-3);
      expect(f.bongX, 0.05);
      f.moveBong(7);
      expect(f.bongX, 0.95);
    });

    test('never more than the maximum on screen', () {
      final f = StarField(random: Random(2), spawnEvery: 0.05, maxStars: 3);
      f.moveBong(0.05);
      for (var i = 0; i < 20; i++) {
        f.step(0.05);
      }
      expect(f.stars.length, lessThanOrEqualTo(3));
    });

    test('the same seed plays the same game', () {
      List<double> run() {
        final f = StarField(random: Random(7));
        for (var i = 0; i < 100; i++) {
          f.step(0.05);
        }
        return [for (final s in f.stars) s.x];
      }

      expect(run(), run());
    });
  });

  group('widget', () {
    Widget host() => LangScope(
          lang: AppLang.en,
          child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WStarGame(random: Random(3))))),
        );

    testWidgets('shows the count and runs', (t) async {
      await t.pumpWidget(host());
      expect(find.text('Stars caught: 0'), findsOneWidget);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byIcon(Icons.star), findsWidgets);
    });

    testWidgets('pause stops the stars, keep playing starts them again', (t) async {
      await t.pumpWidget(host());
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.tap(find.text('Pause'));
      await t.pump();
      final before = t.getTopLeft(find.byIcon(Icons.star).first);
      await t.pump(const Duration(seconds: 1));
      expect(t.getTopLeft(find.byIcon(Icons.star).first), before);
      await t.tap(find.text('Keep playing'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.getTopLeft(find.byIcon(Icons.star).first), isNot(before));
    });

    testWidgets('dragging moves Gaâmtachi', (t) async {
      await t.pumpWidget(host());
      await t.pump();
      final area = find.byType(GestureDetector).first;
      await t.drag(area, const Offset(-200, 0));
      await t.pump();
      // no error, and the widget still stands
      expect(find.text('Pause'), findsOneWidget);
    });

    testWidgets('closing the game leaves nothing running', (t) async {
      await t.pumpWidget(host());
      await t.pump(const Duration(milliseconds: 200));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1)); // no ticker left over to complain
    });
  });
}
