import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/app/advisor_config.dart';
import 'package:gaamtachi/app/web_config.dart';
import 'package:http/http.dart' as http;

void main() {
  const clientId =
      '123456789012-abcdefghijklmnopqrstuvwxyz0123456789.apps.googleusercontent.com';
  const advisorBaseUrl = 'https://gaamtachi-prep.pages.dev';

  test('loads the same-origin runtime config contract', () async {
    Uri? requestedUri;
    final config = await loadWebRuntimeConfig(
      fetch: (uri) async {
        requestedUri = uri;
        return http.Response(
          jsonEncode({
            'googleWebClientId': clientId,
            'advisorBaseUrl': advisorBaseUrl,
          }),
          200,
        );
      },
    );

    expect(requestedUri?.path, '/app-config.json');
    expect(config.googleWebClientId, clientId);
    expect(config.advisorBaseUrl, advisorBaseUrl);
    expect(config.advisorBaseUrlUri, Uri.parse(advisorBaseUrl));
    expect(
      advisorApiUrl(
        '/v1/clinics.signed.json',
        baseUrl: config.advisorBaseUrlUri,
      ),
      Uri.parse('$advisorBaseUrl/v1/clinics.signed.json'),
    );
  });

  test('invalid config responses leave Google sign-in unavailable', () async {
    for (final response in [
      http.Response('not json', 200),
      http.Response(
        '{"googleWebClientId":42,"advisorBaseUrl":"$advisorBaseUrl"}',
        200,
      ),
      http.Response(
        '{"googleWebClientId":"not-a-client-id","advisorBaseUrl":"$advisorBaseUrl"}',
        200,
      ),
      http.Response(
        '{"googleWebClientId":"$clientId","advisorBaseUrl":"$advisorBaseUrl","secret":"must-not-be-present"}',
        200,
      ),
      http.Response(
        '{"googleWebClientId":"$clientId","advisorBaseUrl":"http://insecure.example"}',
        200,
      ),
      http.Response('Not found', 404),
    ]) {
      final config = await loadWebRuntimeConfig(fetch: (_) async => response);
      expect(config.googleWebClientId, isEmpty);
    }

    final unavailable = await loadWebRuntimeConfig(
      fetch: (_) async => throw const SocketException('offline'),
    );
    expect(unavailable, const WebRuntimeConfig());
  });

  test('a stalled config request times out without blocking startup', () async {
    final config = await loadWebRuntimeConfig(
      fetch: (_) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 1),
    );

    expect(config, const WebRuntimeConfig());
  });

  test(
    'the on-prem static fixture uses the same public-only contract',
    () async {
      final fixture = jsonDecode(
        await File('web/app-config.json').readAsString(),
      );

      expect(fixture, containsPair('advisorBaseUrl', advisorBaseUrl));
      final config = WebRuntimeConfig.fromJson(fixture);
      expect(config.advisorBaseUrlUri, Uri.parse(advisorBaseUrl));
      expect(config.googleWebClientId, fixture['googleWebClientId']);
    },
  );
}
