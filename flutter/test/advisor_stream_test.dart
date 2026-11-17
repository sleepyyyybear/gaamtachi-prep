import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/http_advisor_gateway.dart';

// Not compiled or run in the build sandbox (no Dart SDK there).

http.StreamedResponse _sse(String body, {int status = 200}) => http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'text/event-stream'},
    );

HttpAdvisorGateway _gateway(MockClient c, {List<String>? unauthorized}) => HttpAdvisorGateway(
      baseUrl: Uri.parse('https://api.example.test'),
      token: () async => 'gs1.token',
      onUnauthorized: () async => unauthorized?.add('401'),
      client: c,
    );

const _answer =
    'event: answer\ndata: {"answer":"Take it every day.","citations":[{"title":"Guide","version":"2024"}]}\n\n';

Future<AdvisorReply> _ask(HttpAdvisorGateway g, [void Function(String)? onStage]) =>
    g.askStaged(question: 'q', summary: const {'language': 'en'}, onStage: onStage);

void main() {
  test('stages arrive in order, then the answer', () async {
    final seen = <String>[];
    final c = MockClient.streaming((req, _) async {
      expect(req.url.path, '/v1/advisor/ask/stream');
      expect(req.headers['authorization'], 'Bearer gs1.token');
      return _sse(
          'event: stage\ndata: {"stage":"understanding"}\n\n'
          ': ping\n\n'
          'event: stage\ndata: {"stage":"searching"}\n\n'
          'event: stage\ndata: {"stage":"evil <b>"}\n\n'
          '$_answer');
    });
    final r = await _ask(_gateway(c), seen.add);
    expect(seen, ['understanding', 'searching']); // an unknown stage word is ignored
    expect(r.text, 'Take it every day.');
    expect(r.citation, contains('Guide'));
  });

  test('an error event maps to the same reasons as plain status codes', () async {
    for (final e in {422: 'rejected', 500: 'server'}.entries) {
      final c = MockClient.streaming((_, __) async => _sse('event: error\ndata: {"status":${e.key}}\n\n'));
      await expectLater(_ask(_gateway(c)), throwsA(isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', e.value)));
    }
  });

  test('status codes before the stream starts', () async {
    final unauthorized = <String>[];
    for (final e in {401: 'signIn', 403: 'noConsent', 429: 'capReached', 400: 'rejected'}.entries) {
      final c = MockClient.streaming((_, __) async => _sse('', status: e.key));
      await expectLater(
          _ask(_gateway(c, unauthorized: unauthorized)),
          throwsA(isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', e.value)));
    }
    expect(unauthorized, ['401']);
  });

  test('a stream that ends without an answer is offline, never a half answer', () async {
    final c = MockClient.streaming((_, __) async => _sse('event: stage\ndata: {"stage":"writing"}\n\n'));
    await expectLater(_ask(_gateway(c)), throwsA(isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', 'offline')));
  });

  test('an answer the app guard refuses is not shown', () async {
    final c = MockClient.streaming((_, __) async => _sse(
        'event: answer\ndata: {"answer":"See https://example.com","citations":[{"title":"Guide"}]}\n\n'));
    await expectLater(_ask(_gateway(c)), throwsA(isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', 'badAnswer')));
  });

  test('a server without the streaming route falls back to the plain call', () async {
    final paths = <String>[];
    final c = MockClient.streaming((req, _) async {
      paths.add(req.url.path);
      if (req.url.path.endsWith('/stream')) return _sse('', status: 404);
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"answer":"Take it every day.","citations":[{"title":"Guide","version":"1"}]}')),
        200,
      );
    });
    final r = await _ask(_gateway(c));
    expect(paths, ['/v1/advisor/ask/stream', '/v1/advisor/ask']);
    expect(r.text, 'Take it every day.');
  });

  test('no session means nothing is sent', () async {
    var sent = false;
    final c = MockClient.streaming((_, __) async {
      sent = true;
      return _sse(_answer);
    });
    final g = HttpAdvisorGateway(baseUrl: Uri.parse('https://api.example.test'), token: () async => null, client: c);
    await expectLater(_ask(g), throwsA(isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', 'signIn')));
    expect(sent, isFalse);
  });
}
