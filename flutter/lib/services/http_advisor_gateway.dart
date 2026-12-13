import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'advisor_gateway.dart';

/// Talks to our own gateway (never to an AI vendor).
///
///   POST {baseUrl}/v1/advisor/ask/stream      (server-sent events)
///     event: answer  data: {"answer":"...","citations":[{"title":"...","version":"..."}]}
///     event: error   data: {"status":422|500}
///   POST {baseUrl}/v1/advisor/ask             the same call as one JSON reply: [ask], and the
///                                             fallback when the streaming route is not there (404 or 405)
///
/// The request is `{ "schema": 1, "question": "...", "summary": { ... } }`. The question is
/// already redacted by the app. The answer arrives once, after the server responds. The app
/// validates the response shape but does not screen generated answer content. Failures become
/// [AdvisorUnavailable] so the app can say something kind and never shows a half answer.
class HttpAdvisorGateway
    implements CancellableAdvisorGateway, CloudTriageAdvisorGateway {
  HttpAdvisorGateway({
    required this.baseUrl,
    this.token,
    this.onUnauthorized,
    this.cloudTriageEnabled = false,
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
  }) : _http = client ?? http.Client();

  final Uri baseUrl;
  final Future<String?> Function()? token;
  @override
  final bool cloudTriageEnabled;

  /// Called on a 401 so the session can be dropped.
  final Future<void> Function()? onUnauthorized;
  final http.Client _http;
  final Duration timeout;

  Uri _url(String tail) => baseUrl.replace(
    path: '${baseUrl.path.replaceAll(RegExp(r'/+$'), '')}/v1/advisor/$tail',
  );

  /// Plain JSON fallback for callers that do not need a cancellable stream.
  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) => _run(
    question,
    summary,
    conversation,
    AdvisorRequestCancellation(),
    (body, headers, requestCancellation) =>
        _plain(body, headers, requestCancellation),
  );

  @override
  Future<AdvisorReply> askCancellable({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
    required AdvisorRequestCancellation cancellation,
  }) => _run(
    question,
    summary,
    conversation,
    cancellation,
    (body, headers, requestCancellation) =>
        _stream(body, headers, requestCancellation),
  );

  Future<AdvisorReply> _run(
    String question,
    Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation,
    AdvisorRequestCancellation cancellation,
    Future<AdvisorReply> Function(
      String body,
      Map<String, String> headers,
      AdvisorRequestCancellation cancellation,
    )
    call,
  ) async {
    try {
      final t = token == null ? null : await token!();
      if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
      if (token != null && t == null) {
        throw const AdvisorUnavailable(
          'signIn',
        ); // no valid session: nothing is sent
      }
      final body = jsonEncode({
        'schema': 1,
        'question': question,
        'conversation': conversation.map((turn) => turn.toJson()).toList(),
        'summary': summary,
      });
      final headers = {
        'content-type': 'application/json',
        if (t != null) 'authorization': 'Bearer $t',
      };
      final reply = await call(body, headers, cancellation).timeout(
        timeout,
        onTimeout: () {
          cancellation.abortForTimeout();
          throw TimeoutException('Advisor request timed out');
        },
      );
      if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
      return reply;
    } on AdvisorRequestCancelled {
      rethrow;
    } on AdvisorUnavailable {
      if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
      rethrow;
    } on TimeoutException {
      cancellation.abortForTimeout();
      throw const AdvisorUnavailable('offline');
    } on http.ClientException {
      if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
      if (cancellation.isAborted) throw const AdvisorUnavailable('offline');
      throw const AdvisorUnavailable('offline');
    } catch (_) {
      if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
      if (cancellation.isAborted) throw const AdvisorUnavailable('offline');
      throw const AdvisorUnavailable(
        'offline',
      ); // no route, DNS, TLS, a dropped connection
    }
  }

  Future<AdvisorReply> _stream(
    String body,
    Map<String, String> headers,
    AdvisorRequestCancellation cancellation,
  ) async {
    final req =
        http.AbortableRequest(
            'POST',
            _url('ask/stream'),
            abortTrigger: cancellation.abortTrigger,
          )
          ..headers.addAll({...headers, 'accept': 'text/event-stream'})
          ..body = body;
    final resp = await _http.send(req);
    if (resp.statusCode == 404 || resp.statusCode == 405) {
      await resp.stream.drain<void>();
      return _plain(
        body,
        headers,
        cancellation,
      ); // an older server without the streaming route
    }
    if (resp.statusCode != 200) {
      await resp.stream.drain<void>();
      throw await _failure(resp.statusCode);
    }

    String event = '';
    final data = StringBuffer();
    AdvisorReply? reply;
    await for (final line
        in resp.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (cancellation.isAborted) break;
      if (line.isEmpty) {
        final name = event;
        final payload = data.toString();
        event = '';
        data.clear();
        if (name == 'answer') {
          reply = _reply(payload);
          break; // the answer is the last event
        } else if (name == 'error') {
          throw await _failure(_errorStatus(payload));
        }
        continue;
      }
      if (line.startsWith(':')) continue; // keep-alive comment
      if (line.startsWith('event:')) {
        event = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        if (data.isNotEmpty) data.write('\n');
        data.write(line.substring(5).trimLeft());
      }
    }
    if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
    if (reply == null) {
      throw const AdvisorUnavailable(
        'offline',
      ); // the stream ended without an answer
    }
    return reply;
  }

  Future<AdvisorReply> _plain(
    String body,
    Map<String, String> headers,
    AdvisorRequestCancellation cancellation,
  ) async {
    final req =
        http.AbortableRequest(
            'POST',
            _url('ask'),
            abortTrigger: cancellation.abortTrigger,
          )
          ..headers.addAll(headers)
          ..body = body;
    final r = await _http.send(req);
    final responseBody = await r.stream.toBytes();
    if (r.statusCode != 200) throw await _failure(r.statusCode);
    if (cancellation.isUserCancelled) throw const AdvisorRequestCancelled();
    return _reply(utf8.decode(responseBody));
  }

  Future<AdvisorUnavailable> _failure(int status) async {
    switch (status) {
      case 401:
        await onUnauthorized
            ?.call(); // the session lapsed: the app asks the person to sign in again
        return const AdvisorUnavailable('signIn');
      case 403:
        return const AdvisorUnavailable('noConsent');
      case 429:
        return const AdvisorUnavailable('capReached');
      case 503:
        return const AdvisorUnavailable('providerUnavailable');
      case 400:
      case 422:
        return const AdvisorUnavailable('rejected');
      default:
        return const AdvisorUnavailable('server');
    }
  }

  int _errorStatus(String payload) {
    try {
      final j = jsonDecode(payload);
      final s = j is Map ? j['status'] : null;
      return s is int ? s : 500;
    } on FormatException {
      return 500;
    }
  }

  AdvisorReply _reply(String payload) {
    final String answer;
    final List<AdvisorCitation> citations;
    final String route;
    final String? topic;
    AdvisorUsage? usage;
    try {
      final body = jsonDecode(payload);
      if (body is! Map) throw const FormatException();
      final a = body['answer'];
      final c = body['citations'];
      final r =
          body['route'] ??
          'answer'; // older gateways returned answer/citations only
      final t = body['topic'];
      final u = body['usage'];
      if (a is! String ||
          c is! List ||
          r is! String ||
          !const {'answer', 'template', 'help', 'faq'}.contains(r) ||
          (t != null && t is! String) ||
          (u != null &&
              (u is! Map || u['remaining'] is! int || u['total'] is! int))) {
        throw const FormatException();
      }
      answer = a.trim();
      route = r;
      topic = t as String?;
      if (u != null) {
        final remaining = u['remaining'] as int;
        final total = u['total'] as int;
        if (remaining < 0 || total < remaining) throw const FormatException();
        usage = AdvisorUsage(remaining: remaining, total: total);
      }
      if ((route == 'template' && answer.isEmpty) ||
          (route == 'help' && topic != 'crisis')) {
        throw const FormatException();
      }
      citations = [
        for (final x in c)
          if (x is Map && x['title'] is String)
            AdvisorCitation(
              (x['title'] as String).trim(),
              x['version'] is String ? (x['version'] as String).trim() : '',
            ),
      ];
    } on FormatException {
      throw const AdvisorUnavailable('badAnswer');
    }
    return AdvisorReply(
      answer,
      citations.map((c) => c.toString()).join('; '),
      route: route,
      topic: topic,
      usage: usage,
    );
  }
}
