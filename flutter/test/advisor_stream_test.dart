import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:gaamtachi/services/advisor_gateway.dart';
import 'package:gaamtachi/services/http_advisor_gateway.dart';

// Not compiled or run in the build sandbox (no Dart SDK there).

http.StreamedResponse _sse(String body, {int status = 200}) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      status,
      headers: {'content-type': 'text/event-stream'},
    );

HttpAdvisorGateway _gateway(
  MockClient c, {
  List<String>? unauthorized,
  bool cloudTriageEnabled = false,
}) =>
    HttpAdvisorGateway(
      baseUrl: Uri.parse('https://api.example.test'),
      token: () async => 'gs1.token',
      onUnauthorized: () async => unauthorized?.add('401'),
      cloudTriageEnabled: cloudTriageEnabled,
      client: c,
    );

const _answer =
    'event: answer\ndata: {"answer":"Take it every day.","citations":[{"title":"Guide","version":"2024"}]}\n\n';

Future<AdvisorReply> _ask(HttpAdvisorGateway g) => g.askCancellable(
  question: 'q',
  summary: const {'language': 'en'},
  cancellation: AdvisorRequestCancellation(),
);

void main() {
  test('progress events are ignored and the answer is returned', () async {
    final c = MockClient.streaming((req, _) async {
      expect(req.url.path, '/v1/advisor/ask/stream');
      expect(req.headers['authorization'], 'Bearer gs1.token');
      return _sse(
        'event: stage\ndata: {"stage":"searching"}\n\n'
        ': ping\n\n'
        'event: step\ndata: {"text":"Take the missed dose now"}\n\n'
        'event: stage\ndata: {bad json}\n\n'
        '$_answer',
      );
    });
    final r = await _ask(_gateway(c));
    expect(r.text, 'Take it every day.');
    expect(r.citation, contains('Guide'));
  });

  test('SSE answer includes server usage counters', () async {
    final c = MockClient.streaming(
      (_, _) async => _sse(
        'event: answer\ndata: {"answer":"Answer","citations":[],"usage":{"remaining":7,"total":12}}\n\n',
      ),
    );

    final reply = await _ask(_gateway(c));

    expect(reply.usage?.remaining, 7);
    expect(reply.usage?.total, 12);
  });

  test('SSE preserves action routes and the cloud-triage rollout flag', () async {
    final c = MockClient.streaming(
      (_, _) async => _sse(
        'event: answer\ndata: {"route":"help","topic":"crisis","answer":"","citations":[]}\n\n',
      ),
    );
    final gateway = _gateway(c, cloudTriageEnabled: true);
    final reply = await _ask(gateway);
    expect(reply.route, 'help');
    expect(reply.topic, 'crisis');
    expect(reply.text, isEmpty);
    expect(reply.citation, isEmpty);
    expect(gateway.cloudTriageEnabled, isTrue);
  });

  test(
    'an error event maps to the same reasons as plain status codes',
    () async {
      for (final e in {
        422: 'rejected',
        500: 'server',
        503: 'providerUnavailable',
      }.entries) {
        final c = MockClient.streaming(
          (_, _) async => _sse('event: error\ndata: {"status":${e.key}}\n\n'),
        );
        await expectLater(
          _ask(_gateway(c)),
          throwsA(
            isA<AdvisorUnavailable>().having(
              (x) => x.reason,
              'reason',
              e.value,
            ),
          ),
        );
      }
    },
  );

  test('status codes before the stream starts', () async {
    final unauthorized = <String>[];
    for (final e in {
      401: 'signIn',
      403: 'noConsent',
      429: 'capReached',
      503: 'providerUnavailable',
      400: 'rejected',
    }.entries) {
      final c = MockClient.streaming((_, _) async => _sse('', status: e.key));
      await expectLater(
        _ask(_gateway(c, unauthorized: unauthorized)),
        throwsA(
          isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', e.value),
        ),
      );
    }
    expect(unauthorized, ['401']);
  });

  test(
    'a stream that ends without an answer is offline, never a half answer',
    () async {
      final c = MockClient.streaming(
        (_, _) async => _sse('event: stage\ndata: {"stage":"writing"}\n\n'),
      );
      await expectLater(
        _ask(_gateway(c)),
        throwsA(
          isA<AdvisorUnavailable>().having(
            (x) => x.reason,
            'reason',
            'offline',
          ),
        ),
      );
    },
  );

  test(
    'generated answer content is returned without client-side screening',
    () async {
      final c = MockClient.streaming(
        (_, _) async => _sse(
          'event: answer\ndata: {"answer":"See https://example.com","citations":[{"title":"Guide"}]}\n\n',
        ),
      );
      final reply = await _ask(_gateway(c));
      expect(reply.text, 'See https://example.com');
    },
  );

  test(
    'a server without the streaming route falls back to the plain call',
    () async {
      final paths = <String>[];
      final c = MockClient.streaming((req, _) async {
        paths.add(req.url.path);
        if (req.url.path.endsWith('/stream')) return _sse('', status: 404);
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              '{"answer":"Take it every day.","citations":[{"title":"Guide","version":"1"}]}',
            ),
          ),
          200,
        );
      });
      final r = await _ask(_gateway(c));
      expect(paths, ['/v1/advisor/ask/stream', '/v1/advisor/ask']);
      expect(r.text, 'Take it every day.');
    },
  );

  test('SSE and plain fallback share the request cancellation signal', () async {
    final cancellation = AdvisorRequestCancellation();
    final requests = <http.AbortableRequest>[];
    final paths = <String>[];
    final c = MockClient.streaming((request, _) async {
      paths.add(request.url.path);
      requests.add(request as http.AbortableRequest);
      if (request.url.path.endsWith('/stream')) return _sse('', status: 404);
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            '{"answer":"Take it every day.","citations":[{"title":"Guide","version":"1"}]}',
          ),
        ),
        200,
      );
    });

    final reply = await _gateway(c).askCancellable(
      question: 'q',
      summary: const {'language': 'en'},
      cancellation: cancellation,
    );

    expect(paths, ['/v1/advisor/ask/stream', '/v1/advisor/ask']);
    expect(requests, hasLength(2));
    expect(
      requests.every(
        (request) => identical(request.abortTrigger, cancellation.abortTrigger),
      ),
      isTrue,
    );
    expect(reply.text, 'Take it every day.');
  });

  test('cancellation aborts the active SSE request', () async {
    final cancellation = AdvisorRequestCancellation();
    final response = StreamController<List<int>>();
    late http.AbortableRequest request;
    final c = MockClient.streaming((incoming, _) async {
      request = incoming as http.AbortableRequest;
      unawaited(cancellation.abortTrigger.then((_) => response.close()));
      return http.StreamedResponse(response.stream, 200);
    });

    final pending = _gateway(c).askCancellable(
      question: 'q',
      summary: const {'language': 'en'},
      cancellation: cancellation,
    );
    await Future<void>.delayed(Duration.zero);
    expect(identical(request.abortTrigger, cancellation.abortTrigger), isTrue);
    cancellation.cancel();

    await expectLater(pending, throwsA(isA<AdvisorRequestCancelled>()));
  });

  test(
    'cancellation aborts a plain JSON request without returning its answer',
    () async {
      final cancellation = AdvisorRequestCancellation();
      final response = Completer<http.StreamedResponse>();
      final plainStarted = Completer<void>();
      final requests = <http.AbortableRequest>[];
      final c = MockClient.streaming((incoming, _) {
        final request = incoming as http.AbortableRequest;
        requests.add(request);
        if (request.url.path.endsWith('/stream')) {
          return Future.value(_sse('', status: 404));
        }
        plainStarted.complete();
        return response.future;
      });
      final pending = _gateway(c).askCancellable(
        question: 'q',
        summary: const {'language': 'en'},
        cancellation: cancellation,
      );
      await plainStarted.future;
      expect(requests.map((request) => request.url.path), [
        '/v1/advisor/ask/stream',
        '/v1/advisor/ask',
      ]);

      cancellation.cancel();
      response.complete(
        http.StreamedResponse(
          Stream.value(
            utf8.encode(
              '{"answer":"Take it every day.","citations":[{"title":"Guide","version":"1"}]}',
            ),
          ),
          200,
        ),
      );
      await expectLater(pending, throwsA(isA<AdvisorRequestCancelled>()));
      expect(
        requests.every(
          (request) =>
              identical(request.abortTrigger, cancellation.abortTrigger),
        ),
        isTrue,
      );
    },
  );

  test(
    'timeout aborts the transport without becoming user cancellation',
    () async {
      final cancellation = AdvisorRequestCancellation();
      final response = Completer<http.StreamedResponse>();
      late http.AbortableRequest request;
      final c = MockClient.streaming((incoming, _) {
        request = incoming as http.AbortableRequest;
        return response.future;
      });
      final g = HttpAdvisorGateway(
        baseUrl: Uri.parse('https://api.example.test'),
        token: () async => 'gs1.token',
        client: c,
        timeout: const Duration(milliseconds: 10),
      );

      await expectLater(
        g.askCancellable(
          question: 'q',
          summary: const {'language': 'en'},
          cancellation: cancellation,
        ),
        throwsA(
          isA<AdvisorUnavailable>().having(
            (e) => e.reason,
            'reason',
            'offline',
          ),
        ),
      );

      expect(request, isA<http.AbortableRequest>());
      expect(cancellation.reason, AdvisorRequestAbortReason.timeout);
      response.complete(_sse(_answer));
    },
  );

  test('no session means nothing is sent', () async {
    var sent = false;
    final c = MockClient.streaming((_, _) async {
      sent = true;
      return _sse(_answer);
    });
    final g = HttpAdvisorGateway(
      baseUrl: Uri.parse('https://api.example.test'),
      token: () async => null,
      client: c,
    );
    await expectLater(
      _ask(g),
      throwsA(
        isA<AdvisorUnavailable>().having((x) => x.reason, 'reason', 'signIn'),
      ),
    );
    expect(sent, isFalse);
  });
}
