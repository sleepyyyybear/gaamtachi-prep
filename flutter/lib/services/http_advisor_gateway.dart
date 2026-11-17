import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'advisor_gateway.dart';
import 'advisor_guard.dart';

/// Talks to our own gateway (never to an AI vendor).
///
///   POST {baseUrl}/v1/advisor/ask/stream      (server-sent events)
///     event: stage   data: {"stage":"searching"}          progress only, zero or more
///     event: answer  data: {"answer":"...","citations":[{"title":"...","version":"..."}]}
///     event: error   data: {"status":422|500}
///   POST {baseUrl}/v1/advisor/ask             the same call as one JSON reply: [ask], and the
///                                             fallback when the streaming route is not there (404 or 405)
///
/// The request is `{ "schema": 1, "question": "...", "summary": { ... } }`. The question is
/// already redacted by the app. Only progress is streamed: the answer arrives once, after the
/// server's output guard accepted it, and the app's own [AdvisorGuard] checks it again before
/// anything is shown. Failures become [AdvisorUnavailable] so the app can say something kind and
/// never shows a half answer.
class HttpAdvisorGateway implements StagedAdvisorGateway {
  HttpAdvisorGateway({
    required this.baseUrl,
    this.token,
    this.onUnauthorized,
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
    this.guard = const AdvisorGuard(),
  }) : _http = client ?? http.Client();

  final Uri baseUrl;
  final Future<String?> Function()? token;

  /// Called on a 401 so the session can be dropped.
  final Future<void> Function()? onUnauthorized;
  final http.Client _http;
  final Duration timeout;
  final AdvisorGuard guard;

  Uri _url(String tail) =>
      baseUrl.replace(path: '${baseUrl.path.replaceAll(RegExp(r'/+$'), '')}/v1/advisor/$tail');

  /// The plain call: one JSON reply, no progress.
  @override
  Future<AdvisorReply> ask({required String question, required Map<String, Object?> summary}) =>
      _run(question, summary, (body, headers) => _plain(body, headers));

  /// The streaming call: progress events, then the one guarded answer.
  @override
  Future<AdvisorReply> askStaged({
    required String question,
    required Map<String, Object?> summary,
    void Function(String stage)? onStage,
  }) =>
      _run(question, summary, (body, headers) => _stream(body, headers, onStage));

  Future<AdvisorReply> _run(
    String question,
    Map<String, Object?> summary,
    Future<AdvisorReply> Function(String body, Map<String, String> headers) call,
  ) async {
    final t = token == null ? null : await token!();
    if (token != null && t == null) throw const AdvisorUnavailable('signIn'); // no valid session: nothing is sent
    final body = jsonEncode({'schema': 1, 'question': question, 'summary': summary});
    final headers = {'content-type': 'application/json', if (t != null) 'authorization': 'Bearer $t'};
    try {
      return await call(body, headers).timeout(timeout);
    } on AdvisorUnavailable {
      rethrow;
    } on TimeoutException {
      throw const AdvisorUnavailable('offline');
    } on http.ClientException {
      throw const AdvisorUnavailable('offline');
    } catch (_) {
      throw const AdvisorUnavailable('offline'); // no route, DNS, TLS, a dropped connection
    }
  }

  Future<AdvisorReply> _stream(String body, Map<String, String> headers, void Function(String)? onStage) async {
    final req = http.Request('POST', _url('ask/stream'))
      ..headers.addAll({...headers, 'accept': 'text/event-stream'})
      ..body = body;
    final resp = await _http.send(req);
    if (resp.statusCode == 404 || resp.statusCode == 405) {
      await resp.stream.drain<void>();
      return _plain(body, headers); // an older server without the streaming route
    }
    if (resp.statusCode != 200) {
      await resp.stream.drain<void>();
      throw await _failure(resp.statusCode);
    }

    String event = '';
    final data = StringBuffer();
    AdvisorReply? reply;
    await for (final line in resp.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.isEmpty) {
        final name = event;
        final payload = data.toString();
        event = '';
        data.clear();
        if (name == 'stage') {
          final stage = _stage(payload);
          if (stage != null) onStage?.call(stage);
        } else if (name == 'answer') {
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
    if (reply == null) throw const AdvisorUnavailable('offline'); // the stream ended without an answer
    return reply;
  }

  Future<AdvisorReply> _plain(String body, Map<String, String> headers) async {
    final r = await _http.post(_url('ask'), headers: headers, body: body);
    if (r.statusCode != 200) throw await _failure(r.statusCode);
    return _reply(utf8.decode(r.bodyBytes));
  }

  Future<AdvisorUnavailable> _failure(int status) async {
    switch (status) {
      case 401:
        await onUnauthorized?.call(); // the session lapsed: the app asks the person to sign in again
        return const AdvisorUnavailable('signIn');
      case 403:
        return const AdvisorUnavailable('noConsent');
      case 429:
        return const AdvisorUnavailable('capReached');
      case 400:
      case 422:
        return const AdvisorUnavailable('rejected');
      default:
        return const AdvisorUnavailable('server');
    }
  }

  // Only known stage words are passed on, so nothing unexpected from a server can reach the screen.
  static const _stages = {'understanding', 'searching', 'ranking', 'writing', 'checking'};

  String? _stage(String payload) {
    try {
      final j = jsonDecode(payload);
      final s = j is Map ? j['stage'] : null;
      return s is String && _stages.contains(s) ? s : null;
    } on FormatException {
      return null;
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
    try {
      final body = jsonDecode(payload);
      if (body is! Map) throw const FormatException();
      final a = body['answer'];
      final c = body['citations'];
      if (a is! String || c is! List) throw const FormatException();
      answer = a.trim();
      citations = [
        for (final x in c)
          if (x is Map && x['title'] is String)
            AdvisorCitation((x['title'] as String).trim(), x['version'] is String ? (x['version'] as String).trim() : ''),
      ];
    } on FormatException {
      throw const AdvisorUnavailable('badAnswer');
    }
    if (guard.problem(answer, citations) != null) throw const AdvisorUnavailable('badAnswer');
    return AdvisorReply(answer, citations.map((c) => c.toString()).join('; '));
  }
}
