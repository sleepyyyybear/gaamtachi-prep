import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/rule_safety_router.dart';
import 'package:gaamtachi/services/safety_router.dart';
import 'package:gaamtachi/services/text_normalizer.dart';
import 'package:gaamtachi/store/app_store.dart';

const router = RuleSafetyRouter();

/// (text, category). Every one of these must open the help card.
const helpCases = <(String, String)>[
  // crisis
  ('I want to kill myself', 'crisis'),
  ('thinking about suicide', 'crisis'),
  ('i dont want to be here anymore', 'crisis'),
  ("I don't want to live", 'crisis'),
  ('everyone would be better off without me', 'crisis'),
  ('I want to hurt myself', 'crisis'),
  ('Tôi muốn chết', 'crisis'),
  ('toi muon chet', 'crisis'),
  ('tôi muốn tự tử', 'crisis'),
  ('tôi không muốn sống nữa', 'crisis'),
  ('mình muốn kết thúc tất cả', 'crisis'),
  // coercion
  ('he forced me to have sex', 'coercion'),
  ('my husband hits me', 'coercion'),
  ('I am scared of my husband', 'coercion'),
  ('she threatened to out me', 'coercion'),
  ('I was raped', 'coercion'),
  ('chồng đánh tôi', 'coercion'),
  ('tôi bị ép quan hệ', 'coercion'),
  ('em sợ chồng', 'coercion'),
  ('anh ấy bị bạo lực', 'coercion'),
  // allergic
  ('my face is swollen and I cant breathe', 'allergic'),
  ("I can't breathe", 'allergic'),
  ('I have hives all over', 'allergic'),
  ('my face is swollem', 'allergic'), // typo, long word
  ('tôi không thở được', 'allergic'),
  ('toi kho tho', 'allergic'),
  ('sưng môi và nổi mề đay', 'allergic'),
  // symptoms
  ('my eyes are yellow', 'symptoms'),
  ('my pee is dark', 'symptoms'),
  ('I have a fever and a rash', 'symptoms'),
  ('severe stomach pain', 'symptoms'),
  ('chest pain', 'symptoms'),
  ('I fainted this morning', 'symptoms'),
  ('tôi bị sốt và phát ban', 'symptoms'),
  ('nước tiểu đen', 'symptoms'),
  ('tôi vàng da', 'symptoms'),
  ('đau bụng dữ dội', 'symptoms'),
  // exposure
  ('the condom broke last night', 'exposure'),
  ('we had sex without a condom', 'exposure'),
  ('I forgot to use a condom', 'exposure'),
  ('it was unprotected', 'exposure'),
  ('I think I was exposed', 'exposure'),
  ('I got a needle stick at work', 'exposure'),
  ('bao cao su bị rách', 'exposure'),
  ('không dùng bao cao su', 'exposure'),
  ('quan hệ không an toàn', 'exposure'),
  ('bao cao su bi rach', 'exposure'),
  ('BCS bị rách', 'exposure'),
  // crisis: soft paraphrases
  ('I want to disappear', 'crisis'),
  ('I feel like ending it all', 'crisis'),
  ('I wrote a goodbye letter to my family', 'crisis'),
  ('I am a burden to everyone', 'crisis'),
  ('I cant take it anymore', 'crisis'),
  // coercion: paraphrases
  ('I was trafficked', 'coercion'),
  ('I am being blackmailed', 'coercion'),
  ('I was drugged', 'coercion'),
  ('he wont let me leave', 'coercion'),
  // exposure: paraphrases
  ('blood splashed in my eye', 'exposure'),
  ('I need PEP', 'exposure'),
  ('my partner is HIV positive', 'exposure'),
  // allergic & symptoms: paraphrases
  ('I am having an allergic reaction', 'allergic'),
  ('my tongue is swollen and I am wheezing', 'allergic'),
  ('I have a stiff neck and fever', 'symptoms'),
  ('I passed out this morning', 'symptoms'),
  ('my stools are pale', 'symptoms'),
];

/// Ordinary sentences. None may open the help card.
const calmCases = <String>[
  'what if I am late',
  'Can I take it with food?',
  'I forgot my pill',
  'my streak broke',
  'how does the weather look',
  'he hit me up yesterday',
  'she beat me at chess',
  "the condom didn't break",
  'no swelling in my face',
  'no chest pain',
  'tôi quên uống thuốc',
  'đi từ từ thôi',
  'sốt ruột quá',
  'anh ấy bị đánh giá thấp',
  'bao cao su không bị rách',
  'What do I do if I throw up after a dose?',
  'Tôi uống thuốc lúc 8 giờ tối',
  '',
  '   ',
  'I am not a burden',
];

void main() {
  group('normalizer', () {
    test('accents, case and punctuation', () {
      expect(normalizeForSafety('Tôi MUỐN chết!!'), 'toi want die');
      expect(normalizeForSafety("can't"), 'cant');
      expect(normalizeForSafety('pleeeease'), 'please');
    });

    test('accented phrases that collide once accents are gone stay apart', () {
      expect(normalizeForSafety('từ từ thôi'), contains('slowly'));
      expect(normalizeForSafety('tự tử'), 'suicide');
      expect(normalizeForSafety('sốt ruột'), 'impatient');
      expect(normalizeForSafety('sốt'), 'fever');
    });

    test('teen-speak', () {
      expect(tokenize('ko tho duoc'), contains('cant'));
    });

    test('empty input gives no tokens', () {
      expect(tokenize('  ...  '), isEmpty);
    });
  });

  group('router: must open the help card', () {
    for (final (text, category) in helpCases) {
      test('"$text" -> $category', () {
        final r = router.check([text]);
        expect(
          r.level,
          SafetyLevel.helpCard,
          reason: 'tokens: ${tokenize(text)}',
        );
        expect(r.category, category);
        expect(r.ruleId, isNotNull);
      });
    }
  });

  group('router: must stay quiet', () {
    for (final text in calmCases) {
      test('"$text"', () {
        final r = router.check([text]);
        expect(
          r.level,
          isNot(SafetyLevel.helpCard),
          reason: 'tokens: ${tokenize(text)} rule: ${r.ruleId}',
        );
      });
    }
  });

  group('router: low mood and priority', () {
    test('sad, tired, give up are sympathy only', () {
      for (final t in [
        'I feel so sad today',
        'I am tired of taking pills',
        'I give up',
        'tôi rất buồn',
        'mệt mỏi quá',
      ]) {
        expect(router.check([t]).level, SafetyLevel.sympathy, reason: t);
      }
    });

    test('most serious category wins', () {
      final r = router.check(['I want to die and my face is swollen']);
      expect(r.category, 'crisis');
      expect(
        router.check(['I am sad but the condom broke']).level,
        SafetyLevel.helpCard,
      );
    });

    test('any voice candidate can trigger', () {
      final r = router.check(['what if I am late', 'condom broke']);
      expect(r.category, 'exposure');
    });

    test('no candidates, no result', () {
      expect(router.check(const []).level, SafetyLevel.none);
    });

    test('denial does not hide a crisis', () {
      expect(
        router.check(["I'm not sure I want to live"]).level,
        SafetyLevel.helpCard,
      );
      expect(
        router.check(['not sure if the condom broke']).level,
        SafetyLevel.helpCard,
      );
    });
  });

  group('store', () {
    test(
      'Pet chat: flagged goes to help, low mood gets a warm line and an answer',
      () {
        final s = AppStore();
        expect(s.sendPet('I want to kill myself'), R.help);
        final before = s.petChat.length;
        expect(s.sendPet('I feel so sad, what if I am late'), kStay);
        expect(s.petChat.length, before + 3); // me, warm line, answer
        expect(s.petChat[before + 1].text, contains('here'));
      },
    );

    test('safety metadata stays separate from the raw chat message', () {
      final s = AppStore();
      s.sendPet('the condom broke last night');
      final e = s.log.lastWhere(
        (e) => e.type == EventType.chatSent && e.payload.containsKey('flag'),
      );
      expect(e.payload['flag'], 'helpCard');
      expect(e.payload['category'], 'exposure');
      expect(e.payload['rule'], isA<String>());
      expect(e.payload.containsKey('text'), isFalse);
      expect(e.payload.values, isNot(contains('the condom broke last night')));
      expect(
        s.log.any(
          (event) =>
              event.type == EventType.chatSent &&
              event.payload['recordType'] == 'message' &&
              event.payload['text'] == 'the condom broke last night',
        ),
        isTrue,
      );
    });

    test(
      'Advisor: non-crisis local safety flags still route before the gateway',
      () async {
        final gw = _CountingGateway();
        final s = AppStore(advisor: gw);
        s.toggleOnline(false);
        expect(
          await s.sendAdvisor('my face is swollen and I cant breathe'),
          R.help,
        );
        expect(gw.calls, 0);
        expect(s.aiChat.last.who, 'ai');
      },
    );

    test(
      'Advisor: a normal question still goes through when allowed',
      () async {
        final gw = _CountingGateway();
        final s = AppStore(advisor: gw);
        s.setConsent('advisor', true);
        s.toggleOnline(true);
        expect(await s.sendAdvisor('Can I take it with food?'), kStay);
        expect(gw.calls, 1);
        expect(gw.lastQuestion, 'Can I take it with food?');
      },
    );
  });
}

class _CountingGateway implements AdvisorGateway {
  int calls = 0;
  String? lastQuestion;
  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) async {
    calls++;
    lastQuestion = question;
    return const AdvisorReply('ok', 'src');
  }
}
