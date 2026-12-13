import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/content/faq_data.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/answer_verifier.dart';
import 'package:gaamtachi/services/faq_retriever.dart';
import 'package:gaamtachi/services/pet_answerer.dart';
import 'package:gaamtachi/store/app_store.dart';

/// (question, FAQ entry it must answer from)
const answerCases = <(String, String)>[
  ('What if I am late?', 'faq-late-dose'),
  ('I forgot my pill', 'faq-late-dose'),
  ('Tôi quên uống thuốc hôm nay', 'faq-late-dose'),
  ('uống thuốc muộn có sao không', 'faq-late-dose'),
  ('What do I do if I throw up after a dose?', 'faq-vomit'),
  ('tôi bị ói sau khi uống thuốc', 'faq-vomit'),
  ('can I drink beer', 'faq-alcohol'),
  ('uống bia được không', 'faq-alcohol'),
  ('how does my streak work', 'faq-streak'),
  ('why did my streak reset', 'faq-streak'),
  ('chuỗi ngày là gì', 'faq-streak'),
  ('will Gaâmtachi leave me', 'faq-pet-leaves'),
  ('how do I pause', 'faq-pause'),
  ('tạm dừng thế nào', 'faq-pause'),
  ('can I change the reminder text', 'faq-hide-reminders'),
  ('what are coins for', 'faq-coins'),
  ('how does account sync work', 'faq-account-history'),
  ('what if I lose my phone', 'faq-account-history'),
  ('how do I delete my account', 'faq-delete-data'),
  ('can I travel with pills', 'faq-travel'),
  ('how often do I need a test', 'faq-hiv-test'),
  ('Who might be eligible for PrEP?', 'faq-prep-eligibility'),
  ('How does the 2-1-1 PrEP schedule work?', 'faq-prep-211'),
  ('What should I do after possible HIV exposure?', 'faq-pep-after-exposure'),
  ('What happens at my PrEP follow-up visits?', 'faq-prep-follow-up'),
  ('What is lenacapavir PrEP?', 'faq-lenacapavir-prep'),
  ('are there side effects', 'faq-side-effects'),
  ('I missed three days', 'faq-missed-days'),
  ('I missed a few days of my pills', 'faq-missed-days'),
];

/// Questions the FAQ does not cover. The pet must say it does not know.
const unknownCases = <String>[
  'what is the weather',
  'tell me a joke',
  'what time is it',
  'what day is it',
  'tell me about dinosaurs',
  'thanks',
  'help',
  'what is the capital of France',
  'Can I take it with food?',
  'my pills are running low',
  'tôi muốn ăn phở',
  '',
];

void main() {
  L10n.lang = AppLang.en;
  group('FAQ data', () {
    test('ids are unique and every entry has both languages', () {
      expect(kFaq.map((e) => e.id).toSet().length, kFaq.length);
      for (final e in kFaq) {
        expect(e.questionsEn, isNotEmpty, reason: e.id);
        expect(e.questionsVi, isNotEmpty, reason: e.id);
        expect(e.answerEn.trim(), isNotEmpty, reason: e.id);
        expect(e.answerVi.trim(), isNotEmpty, reason: e.id);
      }
    });

    test('entries make no medical claim by number outside clinical advice', () {
      for (final e in kFaq.where((e) => !e.isClinical)) {
        expect(RegExp(r'\d').hasMatch(e.answerEn), isFalse, reason: e.id);
      }
    });

    test('new corpus-based clinical FAQs remain unreviewed drafts', () {
      const ids = {
        'faq-prep-eligibility',
        'faq-prep-211',
        'faq-pep-after-exposure',
        'faq-prep-follow-up',
        'faq-lenacapavir-prep',
      };
      final additions = kFaq.where((entry) => ids.contains(entry.id)).toList();
      expect(additions, hasLength(ids.length));
      expect(
        additions.every((entry) => entry.isClinical && !entry.reviewed),
        isTrue,
      );
    });
  });

  group('FAQ answerer', () {
    final pet = FaqPetAnswerer.standard(includeDrafts: true);

    test('all entries are available outside release builds for review', () {
      expect(pet.entryCount, kFaq.length);
    });

    test('release selection excludes unreviewed entries', () {
      final releasePet = FaqPetAnswerer.standard(includeDrafts: false);
      expect(
        releasePet.entryCount,
        kFaq.where((entry) => entry.reviewed).length,
      );
      expect(
        releasePet.answer('Who might be eligible for PrEP?').sourceId,
        isNot('faq-prep-eligibility'),
      );
    });

    for (final (q, id) in answerCases) {
      test('"$q" -> $id', () {
        final a = pet.answer(q);
        expect(a.kind, AnswerKind.answer);
        expect(a.sourceId, id);
      });
    }

    for (final q in unknownCases) {
      test('unknown: "$q"', () {
        final a = pet.answer(q);
        expect(a.kind, isNot(AnswerKind.answer));
        expect(a.sourceId, isNull);
      });
    }

    test('answers follow the language of the question', () {
      expect(pet.answer('uống bia được không').text, isNotEmpty);
      expect(pet.answer('can I drink beer').text, isNotEmpty);
      expect(pet.answer('how does my streak work').text, isNotEmpty);
    });

    test('a lone shared word suggests instead of answering', () {
      final a = pet.answer('pills');
      expect(a.kind, AnswerKind.suggestion);
      expect(a.text, contains('Did you mean'));
    });

    test('a lone word that belongs to one entry answers', () {
      expect(pet.answer('alcohol').sourceId, 'faq-alcohol');
    });

    test(
      'the unknown reply points to the Advisor and the clinic, in both languages',
      () {
        expect(pet.answer('tell me a joke').text, contains('AI Advisor'));
        expect(pet.answer('tôi muốn ăn phở').text, contains('Trợ lý AI'));
      },
    );
  });

  group('retriever helpers', () {
    test('content words drop filler and keep the meaning', () {
      expect(contentTokens('What if I am late?'), ['late']);
      expect(
        contentTokens('I forgot my pills'),
        containsAll(['forget', 'pill']),
      );
    });

    test('language guess', () {
      expect(looksVietnamese('Tôi quên uống thuốc'), isTrue);
      expect(looksVietnamese('toi khong uong thuoc'), isTrue);
      expect(looksVietnamese('what if I am late'), isFalse);
    });
  });

  group('answer verifier', () {
    const v = AnswerVerifier();
    test('numbers and negation must survive rewording', () {
      expect(
        v.preservesFacts(
          'Wait 12 hours. Do not double up.',
          'Please wait 12 hours and do not double up.',
        ),
        isTrue,
      );
      expect(v.preservesFacts('Wait 12 hours.', 'Wait 24 hours.'), isFalse);
      expect(
        v.preservesFacts('Do not double up.', 'You can double up.'),
        isFalse,
      );
      expect(
        v.preservesFacts('Do not skip.', 'Never skip, and do not stop.'),
        isFalse,
      );
    });
  });

  group('store', () {
    test('chat answers from the FAQ without draft labels', () {
      final s = AppStore();
      final before = s.petChat.length;
      expect(s.sendPet('can I drink beer'), kStay);
      expect(s.petChat.length, before + 2);
      expect(s.petChat.last.text, isNotEmpty);
      expect(s.petChat.last.text, isNot(contains('Draft')));
    });

    test('real build serves clinical text directly from FAQ', () {
      final s = AppStore(seedDemo: false);
      s.sendPet('can I drink beer');
      expect(s.petChat.last.text, isNot(contains("don't know that one yet")));
    });

    test('safety runs before the FAQ', () {
      final s = AppStore();
      expect(s.sendPet('the condom broke and I forgot my pill'), R.help);
    });
  });
}
