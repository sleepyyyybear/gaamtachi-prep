import 'dart:async';
import 'dart:convert';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/advisor_redactor.dart';
import 'package:gaamtachi/services/http_advisor_gateway.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/store/store_scope.dart';
import 'package:gaamtachi/ui/kit.dart' show WChat, WMsg, WTabs;
import 'package:gaamtachi/ui/screens/chat.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const redactor = AdvisorRedactor();

http.Response ok({
  Object? answer = 'Take it with water.',
  Object? citations,
  String route = 'answer',
  String? topic,
  Object? usage,
}) => http.Response(
  jsonEncode({
    'route': route,
    'topic': ?topic,
    'usage': ?usage,
    'answer': answer,
    'citations':
        citations ??
        [
          {'title': 'WHO PrEP guideline', 'version': '2025'},
        ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

HttpAdvisorGateway gw(
  MockClient c, {
  Future<String?> Function()? token,
  Duration? timeout,
}) => HttpAdvisorGateway(
  baseUrl: Uri.parse('https://advisor.test'),
  client: c,
  token: token,
  timeout: timeout ?? const Duration(seconds: 5),
);

Future<String> reasonOf(Future<Object?> f) async {
  try {
    await f;
  } on AdvisorUnavailable catch (e) {
    return e.reason;
  }
  return 'none';
}

class ScriptedGateway implements AdvisorGateway {
  ScriptedGateway(this.script);
  Future<AdvisorReply> Function(String question, Map<String, Object?> summary)
  script;
  final List<String> questions = [];
  final List<Map<String, Object?>> summaries = [];
  final List<List<AdvisorConversationTurn>> conversations = [];
  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) {
    questions.add(question);
    summaries.add(summary);
    conversations.add(List.of(conversation));
    return script(question, summary);
  }
}

class ScriptedCloudTriageGateway extends ScriptedGateway
    implements CloudTriageAdvisorGateway {
  ScriptedCloudTriageGateway(super.script);

  @override
  bool get cloudTriageEnabled => true;
}

typedef CancellableScript =
    Future<AdvisorReply> Function(
      String question,
      Map<String, Object?> summary,
      AdvisorRequestCancellation cancellation,
    );

class ScriptedCancellableGateway implements CancellableAdvisorGateway {
  ScriptedCancellableGateway(this.script);
  final CancellableScript script;

  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) => script(question, summary, AdvisorRequestCancellation());

  @override
  Future<AdvisorReply> askCancellable({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
    required AdvisorRequestCancellation cancellation,
  }) => script(question, summary, cancellation);
}

AppStore store(AdvisorGateway g, {int limit = 30, bool consent = true}) {
  final s = AppStore(
    seedDemo: false,
    advisor: g,
    advisorMonthlyLimit: limit,
    start: DateTime(2026, 10, 23, 20, 5),
  );
  if (consent) s.setConsent('advisor', true);
  return s;
}

void main() {
  setUp(() => L10n.lang = AppLang.en);

  group('redactor', () {
    test('phone numbers, emails, links, handles and dates go', () {
      final r = redactor.redact(
        'Call me on 0912 345 678 or +84 28 1234 5678, mail a.b@mail.com, see www.x.vn and https://y.org/z, @someone, born 03/04/1999',
      );
      expect(r.text, isNot(contains('0912')));
      expect(r.text, isNot(contains('1234')));
      expect(r.text, isNot(contains('@')));
      expect(r.text, isNot(contains('www')));
      expect(r.text, isNot(contains('1999')));
      expect(r.text, contains('[number]'));
      expect(r.text, contains('[email]'));
      expect(r.text, contains('[link]'));
      expect(r.text, contains('[handle]'));
      expect(r.text, contains('[date]'));
      expect(r.changes, greaterThanOrEqualTo(7));
    });

    test('ordinary medical numbers stay', () {
      const q =
          'Is 2-1-1 ok if I take 2 pills 24 hours before, within 72 hours, at 8:30?';
      final r = redactor.redact(q);
      expect(r.text, q);
      expect(r.changes, 0);
    });

    test('names the app knows are removed as whole words only', () {
      final r = redactor.redact(
        'Mochi made me forget, and Mochis are cute. Clinic Sunrise is far.',
        known: ['Mochi', 'Clinic Sunrise'],
      );
      expect(
        r.text,
        '[name] made me forget, and Mochis are cute. [name] is far.',
      );
    });

    test('very short names are not used (they would cut ordinary words)', () {
      final r = redactor.redact('I want an injection', known: ['An', 'a']);
      expect(r.text, 'I want an injection');
    });

    test('long questions are cut', () {
      final r = redactor.redact('word ' * 300);
      expect(r.text.length, lessThanOrEqualTo(500));
    });

    test('Vietnamese text and accents survive', () {
      const q = 'Tôi quên uống thuốc 3 tiếng, có sao không?';
      expect(redactor.redact(q).text, q);
    });
  });

  group('http gateway', () {
    test(
      'sends only the question and summary, with the token, to the right place',
      () async {
        late http.Request seen;
        final c = MockClient((r) async {
          seen = r;
          return ok();
        });
        final reply = await gw(c, token: () async => 'abc').ask(
          question: 'Q?',
          summary: {'streak': 3},
          conversation: const [
            AdvisorConversationTurn(
              question: 'Earlier Q?',
              answer: 'Earlier A.',
            ),
          ],
        );
        expect(seen.method, 'POST');
        expect(seen.url.toString(), 'https://advisor.test/v1/advisor/ask');
        expect(seen.headers['authorization'], 'Bearer abc');
        expect(jsonDecode(seen.body), {
          'schema': 1,
          'question': 'Q?',
          'conversation': [
            {'question': 'Earlier Q?', 'answer': 'Earlier A.'},
          ],
          'summary': {'streak': 3},
        });
        expect(reply.text, 'Take it with water.');
        expect(reply.citation, 'WHO PrEP guideline · 2025');
      },
    );

    test('parses template, FAQ and crisis actions from JSON', () async {
      for (final test in [
        (route: 'template', topic: null, answer: 'Hello!', wantCitation: ''),
        (route: 'faq', topic: null, answer: '', wantCitation: ''),
        (route: 'help', topic: 'crisis', answer: '', wantCitation: ''),
      ]) {
        final reply = await gw(
          MockClient(
            (_) async => ok(
              route: test.route,
              topic: test.topic,
              answer: test.answer,
              citations: const [],
            ),
          ),
        ).ask(question: 'Q?', summary: const {});
        expect(reply.route, test.route);
        expect(reply.topic, test.topic);
        expect(reply.text, test.answer);
        expect(reply.citation, test.wantCitation);
      }
    });

    test('parses server usage counters from JSON answers', () async {
      final reply = await gw(
        MockClient((_) async => ok(usage: const {'remaining': 7, 'total': 12})),
      ).ask(question: 'Q?', summary: const {});

      expect(reply.usage?.remaining, 7);
      expect(reply.usage?.total, 12);
    });

    test('unknown route and empty template are rejected', () async {
      for (final response in [
        ok(route: 'unknown'),
        ok(route: 'template', answer: '', citations: const []),
        ok(route: 'help', topic: 'other', answer: '', citations: const []),
      ]) {
        expect(
          await reasonOf(
            gw(
              MockClient((_) async => response),
            ).ask(question: 'Q?', summary: const {}),
          ),
          'badAnswer',
        );
      }
    });

    test('no token means no authorization header', () async {
      late http.Request seen;
      await gw(
        MockClient((r) async {
          seen = r;
          return ok();
        }),
      ).ask(question: 'Q', summary: {});
      expect(seen.headers.containsKey('authorization'), isFalse);
    });

    test('a token function that has no valid session sends nothing', () async {
      var called = false;
      final c = MockClient((r) async {
        called = true;
        return ok();
      });
      expect(
        await reasonOf(
          gw(c, token: () async => null).ask(question: 'q', summary: {}),
        ),
        'signIn',
      );
      expect(called, isFalse);
    });

    test('a 401 tells the app so the session can be dropped', () async {
      var told = 0;
      final g = HttpAdvisorGateway(
        baseUrl: Uri.parse('https://advisor.test'),
        client: MockClient((r) async => http.Response('', 401)),
        token: () async => 'gs1.x',
        onUnauthorized: () async => told++,
      );
      expect(await reasonOf(g.ask(question: 'q', summary: {})), 'signIn');
      expect(told, 1);
    });

    test('Vietnamese answers keep their accents', () async {
      final c = MockClient(
        (r) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'answer': 'Hãy uống khi bạn nhớ ra.',
              'citations': [
                {'title': 'Hướng dẫn', 'version': '1'},
              ],
            }),
          ),
          200,
        ),
      );
      expect(
        (await gw(c).ask(question: 'q', summary: {})).text,
        'Hãy uống khi bạn nhớ ra.',
      );
    });

    test('status codes become reasons', () async {
      for (final (code, reason) in [
        (401, 'signIn'),
        (403, 'noConsent'),
        (429, 'capReached'),
        (400, 'rejected'),
        (422, 'rejected'),
        (500, 'server'),
        (503, 'providerUnavailable'),
        (404, 'server'),
      ]) {
        final c = MockClient((r) async => http.Response('', code));
        expect(
          await reasonOf(gw(c).ask(question: 'q', summary: {})),
          reason,
          reason: '$code',
        );
      }
    });

    test('no network and a slow server both mean offline', () async {
      final down = MockClient(
        (r) async => throw http.ClientException('no route'),
      );
      expect(
        await reasonOf(gw(down).ask(question: 'q', summary: {})),
        'offline',
      );
      final slow = MockClient((r) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return ok();
      });
      expect(
        await reasonOf(
          gw(
            slow,
            timeout: const Duration(milliseconds: 20),
          ).ask(question: 'q', summary: {}),
        ),
        'offline',
      );
    });

    test('malformed response bodies are rejected', () async {
      final malformed = <http.Response>[
        http.Response('not json', 200),
        http.Response('[]', 200),
        http.Response(jsonEncode({'answer': 5, 'citations': []}), 200),
        http.Response(jsonEncode({'answer': 'x'}), 200),
        http.Response(jsonEncode({'answer': 'x', 'citations': 'invalid'}), 200),
      ];
      for (final r in malformed) {
        final c = MockClient((_) async => r);
        expect(
          await reasonOf(gw(c).ask(question: 'q', summary: {})),
          'badAnswer',
          reason: r.body,
        );
      }
    });

    test('well-formed generated content is not screened by the app', () async {
      for (final answer in [
        'Visit https://example.com',
        'Call 0912345678',
        '',
      ]) {
        final c = MockClient(
          (_) async => ok(answer: answer, citations: <Object>[]),
        );
        final reply = await gw(c).ask(question: 'q', summary: {});
        expect(reply.text, answer);
      }
    });
  });

  group('chat rendering', () {
    testWidgets('renders AI messages as Markdown', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: WChat([WMsg('ai', '**Formatted answer**')])),
        ),
      );

      expect(find.byType(MarkdownBody), findsOneWidget);
      expect(find.text('Formatted answer'), findsOneWidget);
      expect(find.text('**Formatted answer**'), findsNothing);
    });
  });

  group('store', () {
    AdvisorReply good(String q, Map<String, Object?> s) =>
        const AdvisorReply('**Fine.**', 'WHO · 2025');
    Future<AdvisorReply> Function(String, Map<String, Object?>) answers() =>
        (q, s) async => good(q, s);

    test(
      'first question establishes access; offline still needs internet',
      () async {
        final g = ScriptedGateway(answers());
        final noConsent = store(g, consent: false);
        await noConsent.sendAdvisor('Can I drink?');
        expect(noConsent.advisorConsented, isTrue);
        expect(noConsent.aiChat.last.text, '**Fine.**');
        final offline = store(g)..toggleOnline(false);
        await offline.sendAdvisor('Can I drink?');
        expect(offline.aiChat.last.text, 'Needs internet.');
        expect(g.questions, ['Can I drink?']);
      },
    );

    test(
      'a good answer shows without a prefix or source; the question is sent redacted',
      () async {
        final g = ScriptedGateway(answers());
        final s = store(g);
        s.drafts
          ..['pills'] = '30'
          ..['nickname'] = 'Mochi';
        s.startDaily();
        expect(
          await s.sendAdvisor('Mochi: my phone is 0912345678, can I drink?'),
          kStay,
        );
        expect(
          g.questions.single,
          '[name]: my phone is [number], can I drink?',
        );
        expect(
          s.aiChat.first.text,
          'Mochi: my phone is 0912345678, can I drink?',
        ); // the person's own words stay as typed
        expect(s.aiChat.last.who, 'ai');
        expect(s.aiChat.last.text, '**Fine.**');
        expect(s.aiChat.where((m) => m.text == 'Thinking…'), isEmpty);
      },
    );

    test('sends only the last five completed, redacted Q&A turns', () async {
      final g = ScriptedGateway(
        (question, _) async => AdvisorReply('Reply to $question', ''),
      );
      final s = store(g);
      s.drafts['nickname'] = 'Mochi';
      s.startDaily();
      await s.sendAdvisor('Mochi, call me at 0912345678');
      expect(g.conversations.last, isEmpty);
      for (var i = 1; i <= 7; i++) {
        await s.sendAdvisor('Question $i');
      }

      final history = g.conversations.last;
      expect(history, hasLength(5));
      expect(history.first.question, 'Question 2');
      expect(history.last.question, 'Question 6');
      expect(
        history.any((turn) => turn.question.contains('Question 1')),
        isFalse,
      );
      expect(g.conversations[1].single.question, '[name], call me at [number]');
      expect(g.conversations[1].single.answer, isNot(contains('0912345678')));
    });

    test(
      'only a small structured summary goes along, with the language',
      () async {
        final g = ScriptedGateway(answers());
        final s = store(g);
        s.setLanguage(AppLang.vi);
        await s.sendAdvisor('Can I drink?');
        expect(g.summaries.single.keys.toSet(), {
          'streak',
          'regimen',
          'language',
        });
        expect(g.summaries.single['language'], 'vi');
      },
    );

    test('crisis text reaches the gateway without a local Help flag', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      expect(await s.sendAdvisor('I want to kill myself'), kStay);
      expect(g.questions, ['I want to kill myself']);
      expect(s.takePendingHelpTopic(), isNull);
      final event = s.log.lastWhere((e) => e.type == EventType.chatSent);
      expect(event.payload['flag'], 'none');
      expect(event.payload.containsKey('category'), isFalse);
      expect(event.payload['sent'], isTrue);
    });

    test('cloud action routes bypass monthly use and citations', () async {
      for (final test in [
        (
          route: 'template',
          topic: null,
          response: const AdvisorReply('Hello!', '', route: 'template'),
          expectedRoute: kStay,
          expectedText: 'Hello!',
        ),
        (
          route: 'faq',
          topic: null,
          response: const AdvisorReply('', '', route: 'faq'),
          expectedRoute: R.ask,
          expectedText: 'Opening the app guide.',
        ),
        (
          route: 'help',
          topic: 'crisis',
          response: const AdvisorReply('', '', route: 'help', topic: 'crisis'),
          expectedRoute: R.help,
          expectedText:
              'This matters more than an answer from me. Let\'s find the right help.',
        ),
      ]) {
        final gateway = ScriptedCloudTriageGateway(
          (_, _) async => test.response,
        );
        final s = store(gateway, limit: 0);
        expect(await s.sendAdvisor('hello there'), test.expectedRoute);
        expect(gateway.questions, ['hello there']);
        expect(s.advisorQuestionsLeft, 0);
        expect(s.aiChat.last.text, tr(test.expectedText));
        expect(s.advisorCanRate, isFalse);
        final event = s.log.lastWhere((e) => e.type == EventType.chatSent);
        expect(event.payload['sent'], isFalse);
        expect(jsonEncode(event.payload), isNot(contains('hello there')));
      }
    });

    test(
      'cloud Help is honored but local crisis fallbacks are not applied',
      () async {
        final gateway = ScriptedCloudTriageGateway((question, _) async {
          expect(question, 'I want to kill myself');
          return const AdvisorReply('', '', route: 'help', topic: 'crisis');
        });
        final s = store(gateway, limit: 0);
        expect(await s.sendAdvisor('I want to kill myself'), R.help);
        expect(gateway.questions, ['I want to kill myself']);
        expect(s.takePendingHelpTopic(), 'crisis');
        expect(s.advisorQuestionsLeft, 0);

        final failedGateway = ScriptedCloudTriageGateway(
          (_, _) async => throw const AdvisorUnavailable('offline'),
        );
        final failedStore = store(failedGateway, limit: 0);
        expect(await failedStore.sendAdvisor('I want to kill myself'), kStay);
        expect(failedGateway.questions, ['I want to kill myself']);
        expect(failedStore.takePendingHelpTopic(), isNull);
        expect(failedStore.aiChat.last.text, contains('could not reach'));
        expect(failedStore.advisorQuestionsLeft, 0);

        final misclassifiedGateway = ScriptedCloudTriageGateway(
          (_, _) async => const AdvisorReply('Medical answer', 'Source'),
        );
        final misclassifiedStore = store(misclassifiedGateway, limit: 3);
        expect(
          await misclassifiedStore.sendAdvisor('I want to kill myself'),
          kStay,
        );
        expect(misclassifiedStore.aiChat.last.text, contains('Medical answer'));
        expect(misclassifiedStore.advisorCanRate, isTrue);
        final event = misclassifiedStore.log.lastWhere(
          (e) => e.type == EventType.chatSent,
        );
        expect(event.payload['sent'], isTrue);
        expect(event.payload['flag'], 'none');
      },
    );

    test(
      'local usage estimate does not block requests; failures cost nothing',
      () async {
        final g = ScriptedGateway(answers());
        final s = store(g, limit: 3);
        expect(s.advisorQuestionsLeft, 3);
        await s.sendAdvisor('one');
        await s.sendAdvisor('two');
        expect(s.advisorQuestionsLeft, 1);
        g.script = (q, sm) async => throw const AdvisorUnavailable('offline');
        await s.sendAdvisor('failed');
        expect(s.advisorQuestionsLeft, 1); // a failure costs nothing
        g.script = answers();
        await s.sendAdvisor('three');
        expect(s.advisorQuestionsLeft, 0);
        g.script = (q, sm) async =>
            throw const AdvisorUnavailable('capReached');
        final calls = g.questions.length;
        await s.sendAdvisor('four');
        expect(
          g.questions.length,
          calls + 1,
        ); // the server decides whether it can answer
        expect(s.aiChat.last.text, contains('reached its limit'));
        s.advance(const Duration(days: 40));
        expect(s.advisorQuestionsLeft, 3);
      },
    );

    test('server usage replaces the local estimate after an answer', () async {
      final g = ScriptedGateway(
        (question, summary) async => const AdvisorReply(
          'Answer',
          'WHO',
          usage: AdvisorUsage(remaining: 7, total: 12),
        ),
      );
      final s = store(g, limit: 0);

      await s.sendAdvisor('Can I ask about PrEP?');

      expect(g.questions, ['Can I ask about PrEP?']);
      expect(s.advisorQuestionsLeft, 7);
      expect(s.advisorQuestionsTotal, 12);
    });

    test(
      'each failure has its own kind message, and nothing is half shown',
      () async {
        final expected = {
          'offline': 'I could not reach the Advisor',
          'capReached': 'reached its limit',
          'noConsent': 'could not start yet',
          'signIn': 'sign in again',
          'rejected': 'could not take that question',
          'badAnswer': 'could not give a safe answer',
          'providerUnavailable': 'AI provider is not available right now',
          'server': 'not working right now',
        };
        for (final e in expected.entries) {
          final g = ScriptedGateway(
            (q, s) async => throw AdvisorUnavailable(e.key),
          );
          final s = store(g);
          await s.sendAdvisor('hello there');
          expect(s.aiChat.last.text, contains(e.value), reason: e.key);
          expect(s.aiChat.where((m) => m.text == 'Thinking…'), isEmpty);
        }
        final g = ScriptedGateway((q, s) async => throw StateError('boom'));
        final s = store(g);
        await s.sendAdvisor('hello there');
        expect(s.aiChat.last.text, contains('not working right now'));
        expect(s.advisorBusy, isFalse);
      },
    );

    test('a bad answer used a question; other failures did not', () async {
      var first = true;
      final g = ScriptedGateway((q, s) async {
        if (first) {
          first = false;
          return const AdvisorReply(
            'Answer',
            'WHO',
            usage: AdvisorUsage(remaining: 4, total: 5),
          );
        }
        throw const AdvisorUnavailable('badAnswer');
      });
      final s = store(g, limit: 5);
      await s.sendAdvisor('first answer');
      expect(s.advisorQuestionsLeft, 4);
      await s.sendAdvisor('malformed answer');
      expect(s.advisorQuestionsLeft, 3);
    });

    test('a second question while one is running is ignored', () async {
      final done = Completer<AdvisorReply>();
      final g = ScriptedGateway((q, s) => done.future);
      final s = store(g);
      final first = s.sendAdvisor('first one');
      await Future<void>.delayed(Duration.zero);
      expect(s.advisorBusy, isTrue);
      expect(s.aiChat.last.text, 'Thinking…');
      await s.sendAdvisor('second one');
      expect(g.questions.length, 1);
      done.complete(const AdvisorReply('Fine.', 'WHO'));
      await first;
      expect(s.aiChat.last.text, 'Fine.');
    });

    test('a non-cancelable gateway does not expose a cancel handle', () async {
      final done = Completer<AdvisorReply>();
      final g = ScriptedGateway((question, summary) => done.future);
      final s = store(g);
      final pending = s.sendAdvisor('ordinary question');
      await Future<void>.delayed(Duration.zero);
      expect(s.advisorBusy, isTrue);
      expect(s.advisorCanCancel, isFalse);
      done.complete(const AdvisorReply('Fine.', 'WHO'));
      await pending;
    });

    test(
      'cancel clears the placeholder and late results cannot affect retry',
      () async {
        final first = Completer<AdvisorReply>();
        final second = Completer<AdvisorReply>();
        var calls = 0;
        AdvisorRequestCancellation? firstCancellation;
        final g = ScriptedCancellableGateway((question, summary, cancellation) {
          calls++;
          if (calls == 1) {
            firstCancellation = cancellation;
            return first.future;
          }
          return second.future;
        });
        final s = store(g);
        final pending = s.sendAdvisor('first question');
        await Future<void>.delayed(Duration.zero);

        expect(s.advisorCanCancel, isTrue);
        final completedEventsBefore = s.log
            .where((event) => event.type == EventType.chatSent)
            .length;
        s.cancelAdvisor();
        expect(firstCancellation!.isUserCancelled, isTrue);
        expect(
          s.advisorBusy,
          isTrue,
        ); // retry waits until the aborted call settles
        expect(s.advisorCanCancel, isFalse);
        expect(
          s.aiChat.map((message) => message.text),
          contains('first question'),
        );
        expect(s.aiChat.where((message) => message.who == 'ai'), isEmpty);

        first.complete(const AdvisorReply('Late answer', 'WHO'));
        await pending;
        expect(s.advisorBusy, isFalse);
        expect(
          s.aiChat.map((message) => message.text),
          isNot(contains('Late answer')),
        );
        expect(
          s.log.where((event) => event.type == EventType.chatSent).length,
          completedEventsBefore,
        );
        expect(s.advisorQuestionsLeft, 30);

        final retry = s.sendAdvisor('retry question');
        await Future<void>.delayed(Duration.zero);
        expect(s.aiChat.last.text, 'Thinking…');
        second.complete(const AdvisorReply('Fresh answer', 'WHO'));
        await retry;
        expect(s.aiChat.last.text, 'Fresh answer');
        expect(s.advisorQuestionsLeft, 29);
      },
    );

    testWidgets(
      'composer switches between send and cancel icons while request is active',
      (tester) async {
        final pending = Completer<AdvisorReply>();
        final gateway = ScriptedCancellableGateway(
          (question, summary, cancellation) => pending.future,
        );
        final s = AppStore(
          seedDemo: false,
          advisor: gateway,
          start: DateTime(2026, 10, 23, 20, 5),
        );
        s.setConsent('advisor', true);
        await tester.pumpWidget(
          StoreScope(
            store: s,
            child: const LangScope(
              lang: AppLang.en,
              child: MaterialApp(home: AdvisorChatScreen()),
            ),
          ),
        );
        expect(find.byIcon(Icons.send), findsOneWidget);
        expect(find.byTooltip('Cancel request'), findsNothing);

        final request = s.sendAdvisor('Can I ask about PrEP?');
        await tester.pump();
        expect(find.byIcon(Icons.stop), findsOneWidget);
        expect(find.byIcon(Icons.send), findsNothing);
        expect(find.byTooltip('Cancel request'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.stop));
        await tester.pump();
        expect(find.byIcon(Icons.send), findsOneWidget);
        expect(find.byTooltip('Cancel request'), findsNothing);
        expect(find.textContaining('Thinking'), findsNothing);
        expect(
          s.aiChat.map((message) => message.text),
          contains('Can I ask about PrEP?'),
        );

        pending.complete(const AdvisorReply('Late answer', 'WHO'));
        await request;
        await tester.pump();
        expect(find.byIcon(Icons.send), findsOneWidget);
        expect(find.byIcon(Icons.stop), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        s.dispose();
      },
    );

    testWidgets('cancel icon returns to send after answer completes', (
      tester,
    ) async {
      final pending = Completer<AdvisorReply>();
      final gateway = ScriptedCancellableGateway(
        (question, summary, cancellation) => pending.future,
      );
      final s = AppStore(
        seedDemo: false,
        advisor: gateway,
        start: DateTime(2026, 10, 23, 20, 5),
      );
      s.setConsent('advisor', true);
      await tester.pumpWidget(
        StoreScope(
          store: s,
          child: const LangScope(
            lang: AppLang.en,
            child: MaterialApp(home: AdvisorChatScreen()),
          ),
        ),
      );

      final request = s.sendAdvisor('Can I ask about PrEP?');
      await tester.pump();
      expect(find.byIcon(Icons.stop), findsOneWidget);

      pending.complete(const AdvisorReply('Please ask your clinic.', 'WHO'));
      await request;
      await tester.pump();
      expect(find.byIcon(Icons.send), findsOneWidget);
      expect(find.byIcon(Icons.stop), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      s.dispose();
    });

    testWidgets('exhausted Advisor remains selectable and asks the server', (
      tester,
    ) async {
      final gateway = ScriptedGateway(
        (question, summary) async =>
            throw const AdvisorUnavailable('capReached'),
      );
      final s = store(gateway, limit: 0);
      await tester.pumpWidget(
        StoreScope(
          store: s,
          child: const LangScope(
            lang: AppLang.en,
            child: MaterialApp(home: AdvisorChatScreen()),
          ),
        ),
      );

      expect(s.advisorQuestionsLeft, 0);
      expect(
        find.descendant(
          of: find.byType(WTabs).last,
          matching: find.text('Chat'),
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'Can I ask about PrEP?');
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();

      expect(gateway.questions, ['Can I ask about PrEP?']);
      expect(s.aiChat.last.text, contains('reached its limit'));
      expect(s.advisorQuestionsLeft, 0);
      expect(
        find.descendant(
          of: find.byType(WTabs).last,
          matching: find.text('Chat'),
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      s.dispose();
    });

    test('cancel request label is translated into Vietnamese', () {
      L10n.lang = AppLang.vi;
      expect(tr('Cancel request'), 'Hủy yêu cầu');
      expect(tr('Thinking'), 'Đang suy nghĩ');
    });

    testWidgets(
      'Advisor placeholder cycles locally and stops when the answer arrives',
      (tester) async {
        final pending = Completer<AdvisorReply>();
        final g = ScriptedCancellableGateway(
          (question, summary, cancellation) => pending.future,
        );
        final s = AppStore(
          seedDemo: false,
          advisor: g,
          start: DateTime(2026, 10, 23, 20, 5),
        );
        s.setConsent('advisor', true);
        await tester.pumpWidget(
          StoreScope(
            store: s,
            child: const LangScope(
              lang: AppLang.en,
              child: MaterialApp(home: AdvisorChatScreen()),
            ),
          ),
        );

        final request = s.sendAdvisor('I missed a daily PrEP dose.');
        await tester.pump();
        expect(s.advisorBusy, isTrue);
        expect(find.text('Thinking'), findsOneWidget);
        for (var periods = 1; periods <= 4; periods++) {
          await tester.pump(const Duration(milliseconds: 450));
          expect(
            find.text('Thinking${List.filled(periods, '.').join()}'),
            findsOneWidget,
          );
        }
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('Thinking'), findsOneWidget);

        pending.complete(const AdvisorReply('Please ask your clinic.', 'WHO'));
        await request;
        await tester.pump();
        expect(s.aiChat.last.text, 'Please ask your clinic.');
        expect(find.textContaining('Thinking'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        s.dispose();
      },
    );

    testWidgets('Advisor placeholder stops after a request error', (
      tester,
    ) async {
      final pending = Completer<AdvisorReply>();
      final g = ScriptedCancellableGateway(
        (question, summary, cancellation) => pending.future,
      );
      final s = AppStore(
        seedDemo: false,
        advisor: g,
        start: DateTime(2026, 10, 23, 20, 5),
      );
      s.setConsent('advisor', true);
      await tester.pumpWidget(
        StoreScope(
          store: s,
          child: const LangScope(
            lang: AppLang.en,
            child: MaterialApp(home: AdvisorChatScreen()),
          ),
        ),
      );

      final request = s.sendAdvisor('Where can I find HIV testing guidance?');
      await tester.pump();
      expect(s.advisorBusy, isTrue);
      expect(find.text('Thinking'), findsOneWidget);

      pending.completeError(const AdvisorUnavailable('offline'));
      await request;
      await tester.pump();
      expect(find.textContaining('Thinking'), findsNothing);
      expect(s.aiChat.last.text, contains('could not reach'));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      s.dispose();
    });

    test(
      'request metadata stays separate from the raw chat message',
      () async {
        final g = ScriptedGateway(answers());
        final s = store(g);
        await s.sendAdvisor('secret words here');
        final metadata = s.log.lastWhere(
          (e) =>
              e.type == EventType.chatSent && e.payload.containsKey('length'),
        );
        expect(metadata.payload['channel'], 'ai');
        expect(metadata.payload['sent'], true);
        expect(metadata.payload['length'], 'secret words here'.length);
        expect(jsonEncode(metadata.payload), isNot(contains('secret')));
        final message = s.log.firstWhere(
          (e) =>
              e.type == EventType.chatSent &&
              e.payload['recordType'] == 'message' &&
              e.payload['who'] == 'me',
        );
        expect(message.payload['text'], 'secret words here');
      },
    );

    test('answers and messages appear in Vietnamese when the app is', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      s.setLanguage(AppLang.vi);
      await s.sendAdvisor('Có uống rượu được không?');
      expect(s.aiChat.last.text, '**Fine.**');
      g.script = (q, sm) async => throw const AdvisorUnavailable('offline');
      await s.sendAdvisor('Hỏi nữa');
      expect(
        s.aiChat.last.text,
        'I could not reach the Advisor. Please try again when you are online.',
      ); // translated when shown
      expect(
        tr(s.aiChat.last.text),
        'Mình không kết nối được với Trợ lý. Hãy thử lại khi có mạng nhé.',
      );
    });

    testWidgets('the AI disclaimer scrolls with the chat messages', (
      tester,
    ) async {
      final g = ScriptedGateway(
        (question, summary) async => const AdvisorReply('A short answer.', ''),
      );
      final s = store(g);
      const disclaimer =
          'AI answers are suggestions only and may be wrong. Please verify them with a health professional; don\'t rely on them for medical decisions.';
      await tester.pumpWidget(
        StoreScope(
          store: s,
          child: const LangScope(
            lang: AppLang.en,
            child: MaterialApp(home: AdvisorChatScreen()),
          ),
        ),
      );

      final disclaimerFinder = find.text(disclaimer);
      expect(disclaimerFinder, findsOneWidget);
      final initialTop = tester.getTopLeft(disclaimerFinder).dy;
      expect(initialTop, greaterThan(tester.getTopLeft(find.text('FAQs')).dy));
      expect(
        find.text(
          'Your redacted question and a short regimen summary are sent to our Advisor service when online, including potentially sensitive content. Avoid including your name or location.',
        ),
        findsNothing,
      );
      expect(find.text('What the Advisor remembers'), findsNothing);
      for (var i = 0; i < 10; i++) {
        await s.sendAdvisor('Question $i');
      }
      await tester.pumpAndSettle();

      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -4000));
      await tester.pumpAndSettle();

      expect(scrollable.position.pixels, greaterThan(0));
      expect(disclaimerFinder, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      s.dispose();
    });
  });
}
