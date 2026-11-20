import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/content/help_topics.dart';
import 'package:gaamtachi/services/phone_dialer.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

import 'safety_test.dart' show helpCases;

Widget _host(AppStore s) => StoreScope(
      store: s,
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WHelpCard()))),
    );

void main() {
  group('topics', () {
    test('every safety category that opens the card has a topic of its own', () {
      for (final (_, category) in helpCases) {
        expect(helpTopicForCategory(category), category, reason: category);
      }
    });

    test('low mood and unknown categories have no card', () {
      expect(helpTopicForCategory('low_mood'), isNull);
      expect(helpTopicForCategory(null), isNull);
      expect(helpTopicById(null).id, 'exposure');
      expect(helpTopicById('nonsense').id, 'exposure');
    });

    test('every topic has text, a next step, and is marked for review', () {
      for (final t in kHelpTopics) {
        expect(t.title.isNotEmpty && t.body.isNotEmpty && t.chip.isNotEmpty, isTrue, reason: t.id);
        expect(t.next, isNotNull, reason: t.id);
        expect(t.reviewed, isFalse, reason: t.id); // flips only after clinical sign-off
      }
      expect(kHelpTopics.map((t) => t.id).toSet().length, kHelpTopics.length);
    });

    test('crisis and coercion do not point to a PEP clinic', () {
      expect(helpTopicById('crisis').clinics, isFalse);
      expect(helpTopicById('crisis').emergency, isTrue);
      expect(helpTopicById('coercion').hide, isTrue);
    });
  });

  group('store', () {
    test('a flagged Gaâmtachi message aims the card at its topic, read once', () {
      for (final (text, category) in helpCases) {
        final s = AppStore();
        expect(s.sendPet(text), R.help, reason: text);
        expect(s.takePendingHelpTopic(), category, reason: text);
        expect(s.takePendingHelpTopic(), isNull, reason: text);
      }
    });

    test('a flagged Advisor message does the same', () async {
      final s = AppStore();
      expect(await s.sendAdvisor('my face is swollen and I cant breathe'), R.help);
      expect(s.takePendingHelpTopic(), 'allergic');
    });

    test('a normal message leaves nothing behind', () {
      final s = AppStore();
      s.sendPet('what time is it');
      expect(s.takePendingHelpTopic(), isNull);
    });

    test('an old flag does not survive: the next plain tap on Help finds nothing', () {
      final s = AppStore();
      s.sendPet('I want to kill myself');
      s.takePendingHelpTopic(); // the card opened and consumed it
      expect(s.takePendingHelpTopic(), isNull);
    });

    test('emergency call dials the emergency number and logs nothing', () async {
      final dial = RecordingPhoneDialer();
      final s = AppStore(dialer: dial);
      final before = s.log.length;
      await s.callEmergency();
      expect(dial.dialed, [kEmergencyNumber]);
      expect(s.log.length, before);
    });
  });

  group('card', () {
    testWidgets('opens on the flagged topic', (t) async {
      final s = AppStore();
      s.sendPet('I want to kill myself');
      await t.pumpWidget(_host(s));
      expect(find.text('You don\'t have to carry this alone'), findsOneWidget);
      expect(find.text('Call emergency services · $kEmergencyNumber'), findsOneWidget);
      expect(find.text('Open the clinic list'), findsNothing);
    });

    testWidgets('a plain tap on Help opens on the first topic', (t) async {
      final s = AppStore();
      await t.pumpWidget(_host(s));
      expect(find.text('If you think you may have been exposed'), findsOneWidget);
      expect(find.textContaining('Call emergency services'), findsNothing);
      expect(find.text('Open the clinic list'), findsOneWidget);
    });

    testWidgets('chips switch the topic by hand', (t) async {
      final s = AppStore();
      await t.pumpWidget(_host(s));
      await t.tap(find.text('Pressure or abuse'));
      await t.pumpAndSettle();
      expect(find.text('No one has the right to force or hurt you'), findsOneWidget);
      expect(find.text('Hide the health screens'), findsOneWidget);
    });

    testWidgets('the emergency button dials', (t) async {
      final dial = RecordingPhoneDialer();
      final s = AppStore(dialer: dial);
      s.sendPet('my face is swollen and I cant breathe');
      await t.pumpWidget(_host(s));
      await t.tap(find.text('Call emergency services · $kEmergencyNumber'));
      await t.pump();
      expect(dial.dialed, [kEmergencyNumber]);
    });
  });
}
