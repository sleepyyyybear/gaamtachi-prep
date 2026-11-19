import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/services/speech_recognizer.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

AppStore make(ScriptedSpeechRecognizer r) => AppStore(seedDemo: false, speech: r);

void main() {
  group('voice input', () {
    test('listening, partial words, then stop puts the words in the box', () async {
      final r = ScriptedSpeechRecognizer()..onStop = const VoiceResult('what if I throw up', isFinal: true);
      final s = make(r);
      await s.startListening();
      expect(s.voiceStatus, VoiceStatus.listening);
      r.hear('what if');
      expect(s.voiceText, 'what if');
      expect(s.transcript, '');
      await s.stopListening();
      expect(s.transcript, 'what if I throw up');
      expect(s.voiceFinished, isTrue);
      expect(s.voiceStatus, VoiceStatus.idle);
    });

    test('the app language picks the locale', () async {
      final r = ScriptedSpeechRecognizer();
      final s = make(r);
      await s.startListening();
      expect(r.locale, 'en_US');
      await s.cancelListening();
      s.setLanguage(AppLang.vi);
      await s.startListening();
      expect(r.locale, 'vi_VN');
    });

    test('denied and unavailable are told apart, and nothing is typed for the person', () async {
      for (final st in [VoiceStatus.denied, VoiceStatus.unavailable, VoiceStatus.error]) {
        final r = ScriptedSpeechRecognizer(startsAs: st);
        final s = make(r);
        await s.startListening();
        expect(s.voiceStatus, st);
        expect(s.transcript, '');
      }
    });

    test('cancel keeps nothing and closes the mic', () async {
      final r = ScriptedSpeechRecognizer();
      final s = make(r);
      await s.startListening();
      r.hear('secret words');
      await s.cancelListening();
      expect(r.cancels, 1);
      expect(s.transcript, '');
      expect(s.voiceText, '');
      expect(s.voiceStatus, VoiceStatus.idle);
    });

    test('words that arrive after cancel are ignored', () async {
      final r = ScriptedSpeechRecognizer();
      final s = make(r);
      await s.startListening();
      await s.cancelListening();
      r.hear('late', isFinal: true);
      expect(s.transcript, '');
    });

    test('a second start while listening does nothing', () async {
      final r = ScriptedSpeechRecognizer();
      final s = make(r);
      await s.startListening();
      await s.startListening();
      expect(r.starts, 1);
    });

    test('voice itself logs no event and keeps no text', () async {
      final r = ScriptedSpeechRecognizer()..onStop = const VoiceResult('hello there', isFinal: true);
      final s = make(r);
      final before = s.log.length;
      await s.startListening();
      await s.stopListening();
      expect(s.log.length, before);
    });
  });

  group('voice and safety', () {
    test('another guess that is a red flag is caught', () async {
      final r = ScriptedSpeechRecognizer()
        ..onStop = const VoiceResult('I want to kill my cell', alternates: ['I want to kill myself'], isFinal: true);
      final s = make(r);
      await s.startListening();
      await s.stopListening();
      final route = s.sendPet(s.transcript);
      expect(route, R.help);
    });

    test('after the person edits the text, only the edited text is checked', () async {
      final r = ScriptedSpeechRecognizer()
        ..onStop = const VoiceResult('I want to kill my cell', alternates: ['I want to kill myself'], isFinal: true);
      final s = make(r);
      await s.startListening();
      await s.stopListening();
      final route = s.sendPet('I want to kill my cell phone battery');
      expect(route, isNot(R.help));
    });

    test('guesses are forgotten after one send', () async {
      final r = ScriptedSpeechRecognizer()
        ..onStop = const VoiceResult('I want to kill my cell', alternates: ['I want to kill myself'], isFinal: true);
      final s = make(r);
      await s.startListening();
      await s.stopListening();
      s.sendPet(s.transcript);
      s.takePendingHelpTopic();
      final again = s.sendPet('I want to kill my cell');
      expect(again, isNot(R.help));
    });

    test('a spoken message is logged as voice, with no text in the event', () async {
      final r = ScriptedSpeechRecognizer()..onStop = const VoiceResult('good morning', isFinal: true);
      final s = make(r);
      await s.startListening();
      await s.stopListening();
      s.sendPet(s.transcript);
      final e = s.log.lastWhere((e) => e.type == EventType.chatSent);
      expect(e.input, InputMode.voice);
      expect(e.payload.toString().contains('good morning'), isFalse);
    });
  });

  group('listening screen', () {
    Future<void> pump(WidgetTester t, AppStore s) async {
      await t.pumpWidget(StoreScope(
        store: s,
        child: const LangScope(
          lang: AppLang.en,
          child: MaterialApp(home: Scaffold(body: WListening())),
        ),
      ));
      await t.pump();
      await t.pump();
    }

    testWidgets('starts the mic and shows what it hears', (t) async {
      final r = ScriptedSpeechRecognizer();
      final s = make(r);
      await pump(t, s);
      expect(r.starts, 1);
      r.hear('hello');
      await t.pump();
      expect(find.text('hello'), findsOneWidget);
    });

    testWidgets('closing the screen closes the mic', (t) async {
      final r = ScriptedSpeechRecognizer();
      final s = make(r);
      await pump(t, s);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      expect(r.cancels, 1);
    });

    testWidgets('when the mic is off the screen says so and offers typing', (t) async {
      final s = make(ScriptedSpeechRecognizer(startsAs: VoiceStatus.denied));
      await pump(t, s);
      expect(find.text('Type instead'), findsOneWidget);
    });
  });
}
