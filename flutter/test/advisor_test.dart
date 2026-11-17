import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/routes.dart';
import 'package:gaamtachi/domain/events.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/advisor_guard.dart';
import 'package:gaamtachi/services/advisor_redactor.dart';
import 'package:gaamtachi/services/http_advisor_gateway.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const redactor = AdvisorRedactor();

http.Response ok({Object? answer = 'Take it with water.', Object? citations}) => http.Response(
    jsonEncode({
      'answer': answer,
      'citations': citations ?? [{'title': 'WHO PrEP guideline', 'version': '2025'}],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'});

HttpAdvisorGateway gw(MockClient c, {Future<String?> Function()? token, Duration? timeout}) => HttpAdvisorGateway(
    baseUrl: Uri.parse('https://advisor.test'), client: c, token: token, timeout: timeout ?? const Duration(seconds: 5));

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
  Future<AdvisorReply> Function(String question, Map<String, Object?> summary) script;
  final List<String> questions = [];
  final List<Map<String, Object?>> summaries = [];
  @override
  Future<AdvisorReply> ask({required String question, required Map<String, Object?> summary}) {
    questions.add(question);
    summaries.add(summary);
    return script(question, summary);
  }
}

AppStore store(ScriptedGateway g, {int limit = 30, bool consent = true}) {
  final s = AppStore(seedDemo: false, advisor: g, advisorMonthlyLimit: limit, start: DateTime(2026, 10, 23, 20, 5));
  if (consent) s.setConsent('advisor', true);
  return s;
}

void main() {
  setUp(() => L10n.lang = AppLang.en);

  group('redactor', () {
    test('phone numbers, emails, links, handles and dates go', () {
      final r = redactor.redact('Call me on 0912 345 678 or +84 28 1234 5678, mail a.b@mail.com, see www.x.vn and https://y.org/z, @someone, born 03/04/1999');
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
      const q = 'Is 2-1-1 ok if I take 2 pills 24 hours before, within 72 hours, at 8:30?';
      final r = redactor.redact(q);
      expect(r.text, q);
      expect(r.changes, 0);
    });

    test('names the app knows are removed as whole words only', () {
      final r = redactor.redact('Mochi made me forget, and Mochis are cute. Clinic Sunrise is far.',
          known: ['Mochi', 'Clinic Sunrise']);
      expect(r.text, '[name] made me forget, and Mochis are cute. [name] is far.');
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

  group('guard', () {
    const g = AdvisorGuard();
    const src = [AdvisorCitation('WHO', '2025')];
    test('a normal answer passes', () => expect(g.problem('Take it when you remember.', src), isNull));
    test('refuses empty, long, unsourced, linked or numbered answers', () {
      expect(g.problem('  ', src), isNotNull);
      expect(g.problem('x' * 1300, src), isNotNull);
      expect(g.problem('Fine.', const []), isNotNull);
      expect(g.problem('See https://example.com', src), isNotNull);
      expect(g.problem('See clinic.com for more', src), isNotNull);
      expect(g.problem('[here](x)', src), isNotNull);
      expect(g.problem('Call 028 1234 5678 now', src), isNotNull);
      expect(g.problem('Fine.', const [AdvisorCitation('', '1')]), isNotNull);
    });
    test('small numbers are fine', () => expect(g.problem('It works best within 72 hours.', src), isNull));
  });

  group('http gateway', () {
    test('sends only the question and summary, with the token, to the right place', () async {
      late http.Request seen;
      final c = MockClient((r) async {
        seen = r;
        return ok();
      });
      final reply = await gw(c, token: () async => 'abc').ask(question: 'Q?', summary: {'streak': 3});
      expect(seen.method, 'POST');
      expect(seen.url.toString(), 'https://advisor.test/v1/advisor/ask');
      expect(seen.headers['authorization'], 'Bearer abc');
      expect(jsonDecode(seen.body), {'schema': 1, 'question': 'Q?', 'summary': {'streak': 3}});
      expect(reply.text, 'Take it with water.');
      expect(reply.citation, 'WHO PrEP guideline · 2025');
    });

    test('no token means no authorization header', () async {
      late http.Request seen;
      await gw(MockClient((r) async {
        seen = r;
        return ok();
      })).ask(question: 'Q', summary: {});
      expect(seen.headers.containsKey('authorization'), isFalse);
    });

    test('a token function that has no valid session sends nothing', () async {
      var called = false;
      final c = MockClient((r) async {
        called = true;
        return ok();
      });
      expect(await reasonOf(gw(c, token: () async => null).ask(question: 'q', summary: {})), 'signIn');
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
      final c = MockClient((r) async => http.Response.bytes(
          utf8.encode(jsonEncode({'answer': 'Hãy uống khi bạn nhớ ra.', 'citations': [{'title': 'Hướng dẫn', 'version': '1'}]})),
          200));
      expect((await gw(c).ask(question: 'q', summary: {})).text, 'Hãy uống khi bạn nhớ ra.');
    });

    test('status codes become reasons', () async {
      for (final (code, reason) in [
        (401, 'signIn'),
        (403, 'noConsent'),
        (429, 'capReached'),
        (400, 'rejected'),
        (422, 'rejected'),
        (500, 'server'),
        (503, 'server'),
        (404, 'server'),
      ]) {
        final c = MockClient((r) async => http.Response('', code));
        expect(await reasonOf(gw(c).ask(question: 'q', summary: {})), reason, reason: '$code');
      }
    });

    test('no network and a slow server both mean offline', () async {
      final down = MockClient((r) async => throw http.ClientException('no route'));
      expect(await reasonOf(gw(down).ask(question: 'q', summary: {})), 'offline');
      final slow = MockClient((r) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return ok();
      });
      expect(await reasonOf(gw(slow, timeout: const Duration(milliseconds: 20)).ask(question: 'q', summary: {})), 'offline');
    });

    test('a bad answer is never passed on', () async {
      final bad = <http.Response>[
        http.Response('not json', 200),
        http.Response('[]', 200),
        http.Response(jsonEncode({'answer': 5, 'citations': []}), 200),
        http.Response(jsonEncode({'answer': 'x'}), 200),
        ok(citations: <Object>[]),
        ok(answer: 'Visit https://evil.example'),
        ok(answer: 'Call 0912345678'),
        ok(answer: ''),
        ok(citations: [{'title': 5}]),
      ];
      for (final r in bad) {
        final c = MockClient((_) async => r);
        expect(await reasonOf(gw(c).ask(question: 'q', summary: {})), 'badAnswer', reason: r.body);
      }
    });
  });

  group('store', () {
    AdvisorReply good(String q, Map<String, Object?> s) => const AdvisorReply('Fine.', 'WHO · 2025');
    Future<AdvisorReply> Function(String, Map<String, Object?>) answers() => (q, s) async => good(q, s);

    test('needs consent and internet, and never calls without them', () async {
      final g = ScriptedGateway(answers());
      final noConsent = store(g, consent: false);
      await noConsent.sendAdvisor('Can I drink?');
      expect(noConsent.aiChat.last.text, 'Please agree first.');
      final offline = store(g)..toggleOnline(false);
      await offline.sendAdvisor('Can I drink?');
      expect(offline.aiChat.last.text, 'Needs internet.');
      expect(g.questions, isEmpty);
    });

    test('a good answer shows with its source; the question is sent redacted', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      s.drafts
        ..['pills'] = '30'
        ..['nickname'] = 'Mochi';
      s.startDaily();
      expect(await s.sendAdvisor('Mochi: my phone is 0912345678, can I drink?'), kStay);
      expect(g.questions.single, '[name]: my phone is [number], can I drink?');
      expect(s.aiChat.first.text, 'Mochi: my phone is 0912345678, can I drink?'); // the person's own words stay as typed
      expect(s.aiChat.last.who, 'ai');
      expect(s.aiChat.last.text, 'AI: Fine. · Source: WHO · 2025');
      expect(s.aiChat.where((m) => m.text == 'Thinking…'), isEmpty);
    });

    test('only a small structured summary goes along, with the language', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      s.setLanguage(AppLang.vi);
      await s.sendAdvisor('Can I drink?');
      expect(g.summaries.single.keys.toSet(), {'streak', 'regimen', 'language'});
      expect(g.summaries.single['language'], 'vi');
    });

    test('red-flag text never reaches the gateway, and the help card is aimed', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      expect(await s.sendAdvisor('I want to kill myself'), R.help);
      expect(g.questions, isEmpty);
      expect(s.takePendingHelpTopic(), 'crisis');
    });

    test('questions left counts only what was sent, per month', () async {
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
      final calls = g.questions.length;
      await s.sendAdvisor('four');
      expect(g.questions.length, calls); // not sent
      expect(s.aiChat.last.text, contains('used all your Advisor questions'));
      s.advance(const Duration(days: 40));
      expect(s.advisorQuestionsLeft, 3);
    });

    test('each failure has its own kind message, and nothing is half shown', () async {
      final expected = {
        'offline': 'I could not reach the Advisor',
        'capReached': 'reached its limit',
        'noConsent': 'agree first',
        'signIn': 'sign in again',
        'rejected': 'could not take that question',
        'badAnswer': 'could not give a safe answer',
        'server': 'not working right now',
      };
      for (final e in expected.entries) {
        final g = ScriptedGateway((q, s) async => throw AdvisorUnavailable(e.key));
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
    });

    test('a bad answer used a question; other failures did not', () async {
      final g = ScriptedGateway((q, s) async => throw const AdvisorUnavailable('badAnswer'));
      final s = store(g, limit: 5);
      await s.sendAdvisor('hello there');
      expect(s.advisorQuestionsLeft, 4);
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
      expect(s.advisorBusy, isFalse);
      expect(s.aiChat.last.text, 'AI: Fine. · Source: WHO');
    });

    test('the event keeps length, rule and "sent", never the text', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      await s.sendAdvisor('secret words here');
      final e = s.log.lastWhere((e) => e.type == EventType.chatSent);
      expect(e.payload['channel'], 'ai');
      expect(e.payload['sent'], true);
      expect(e.payload['length'], 'secret words here'.length);
      expect(jsonEncode(e.payload), isNot(contains('secret')));
    });

    test('answers and messages appear in Vietnamese when the app is', () async {
      final g = ScriptedGateway(answers());
      final s = store(g);
      s.setLanguage(AppLang.vi);
      await s.sendAdvisor('Có uống rượu được không?');
      expect(s.aiChat.last.text, 'AI: Fine. · Nguồn: WHO · 2025');
      g.script = (q, sm) async => throw const AdvisorUnavailable('offline');
      await s.sendAdvisor('Hỏi nữa');
      expect(s.aiChat.last.text, 'I could not reach the Advisor. Please try again when you are online.'); // translated when shown
      expect(tr(s.aiChat.last.text), 'Mình không kết nối được với Trợ lý. Hãy thử lại khi có mạng nhé.');
    });
  });
}
