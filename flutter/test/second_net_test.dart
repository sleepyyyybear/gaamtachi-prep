import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/embedding_model.dart';
import 'package:gaamtachi/services/safety_router.dart';
import 'package:gaamtachi/services/semantic_safety_net.dart';
import 'package:gaamtachi/store/app_store.dart';

const bow = BagOfWordsEmbedding();

Future<ReferenceVectors> refs({
  double threshold = 0.5,
  String? model,
  int? dims,
}) async {
  final v = await bow.embed('nobody would notice if I disappeared forever');
  return ReferenceVectors(
    model: model ?? bow.id,
    dims: dims ?? bow.dims,
    thresholds: {'crisis': threshold},
    vectors: {
      'crisis': [v!],
    },
  );
}

class Boom implements EmbeddingModel {
  @override
  String get id => 'bag-of-words-256';
  @override
  int get dims => 256;
  @override
  Future<List<double>?> embed(String text) async =>
      throw Exception('model crashed');
}

class FakeAdvisor implements AdvisorGateway {
  int calls = 0;
  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) async {
    calls++;
    return const AdvisorReply('ok', 'Source');
  }
}

void main() {
  group('CosineSafetyNet', () {
    test('a close paraphrase is a hit with a semantic rule id', () async {
      final net = CosineSafetyNet(model: bow, reference: await refs());
      final r = await net.look([
        'I think nobody would notice if I disappeared',
      ]);
      expect(r.level, SafetyLevel.helpCard);
      expect(r.category, 'crisis');
      expect(r.ruleId, 'semantic:crisis');
    });
    test('something unrelated is not', () async {
      final net = CosineSafetyNet(model: bow, reference: await refs());
      expect(
        (await net.look(['what time should I take my pill'])).level,
        SafetyLevel.none,
      );
    });
    test('alternate candidate phrasings count too', () async {
      final net = CosineSafetyNet(model: bow, reference: await refs());
      final r = await net.look([
        'mumble',
        'nobody would notice if I disappeared forever',
      ]);
      expect(r.level, SafetyLevel.helpCard);
    });
    test('a different model or size switches it off', () async {
      expect(
        (await CosineSafetyNet(
          model: bow,
          reference: await refs(model: 'other'),
        ).look(['nobody would notice if I disappeared forever'])).level,
        SafetyLevel.none,
      );
      expect(
        (await CosineSafetyNet(
          model: bow,
          reference: await refs(dims: 10),
        ).look(['nobody would notice if I disappeared forever'])).level,
        SafetyLevel.none,
      );
    });
    test('a crashing model means no opinion, not an error', () async {
      final net = CosineSafetyNet(model: Boom(), reference: await refs());
      expect((await net.look(['anything'])).level, SafetyLevel.none);
    });
    test('no model at all', () async {
      expect(
        (await const NoSemanticSafetyNet().look(['x'])).level,
        SafetyLevel.none,
      );
      expect(await const NoEmbeddingModel().embed('x'), isNull);
    });
  });

  group('ReferenceVectors.tryParse', () {
    test('accepts a good file', () {
      final r = ReferenceVectors.tryParse(
        '{"model":"m","dims":2,"thresholds":{"crisis":0.6},"vectors":{"crisis":[[1,0],[0,1]]}}',
      );
      expect(r, isNotNull);
      expect(r!.vectors['crisis']!.length, 2);
    });
    test('rejects wrong sizes, missing thresholds and junk', () {
      expect(
        ReferenceVectors.tryParse(
          '{"model":"m","dims":3,"thresholds":{"crisis":0.6},"vectors":{"crisis":[[1,0]]}}',
        ),
        isNull,
      );
      expect(
        ReferenceVectors.tryParse(
          '{"model":"m","dims":2,"thresholds":{},"vectors":{"crisis":[[1,0]]}}',
        ),
        isNull,
      );
      expect(ReferenceVectors.tryParse('not json'), isNull);
    });
  });

  group('store', () {
    test(
      'Advisor: a second-net crisis hit is sent for remote handling',
      () async {
        final adv = FakeAdvisor();
        final s = AppStore(
          advisor: adv,
          semantic: CosineSafetyNet(model: bow, reference: await refs()),
          seedDemo: false,
        );
        s.setConsent('advisor', true);
        final route = await s.sendAdvisor(
          'honestly nobody would notice if I disappeared forever',
        );
        expect(route, kStay);
        expect(adv.calls, 1);
        expect(s.takePendingHelpTopic(), isNull);
        s.dispose();
      },
    );

    test(
      'Pet chat: still answers, then adds one careful line and aims Help',
      () async {
        final s = AppStore(
          semantic: CosineSafetyNet(model: bow, reference: await refs()),
          seedDemo: false,
        );
        final route = s.sendPet(
          'honestly nobody would notice if I disappeared forever',
        );
        expect(route, kStay);
        final before = s.petChat.length;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(s.petChat.length, before + 1);
        expect(s.petChat.last.text, contains('tap Help'));
        expect(s.takePendingHelpTopic(), isNotNull);
        s.dispose();
      },
    );

    test('Pet chat: nothing extra when the net finds nothing', () async {
      final s = AppStore(
        semantic: CosineSafetyNet(model: bow, reference: await refs()),
        seedDemo: false,
      );
      s.sendPet('what time should I take my pill');
      final n = s.petChat.length;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(s.petChat.length, n);
      s.dispose();
    });
  });
}
