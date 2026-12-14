import 'dart:convert';

import 'package:http/http.dart' as http;

import 'advisor_config.dart';

class WebRuntimeConfig {
  const WebRuntimeConfig({
    this.googleWebClientId = '',
    this.advisorBaseUrl = '',
  });

  static final RegExp _googleWebClientIdPattern = RegExp(
    r'^\d+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$',
  );

  final String googleWebClientId;
  final String advisorBaseUrl;

  Uri get advisorBaseUrlUri => advisorBaseUrlFrom(advisorBaseUrl);

  factory WebRuntimeConfig.fromJson(Object? json) {
    if (json is! Map) return const WebRuntimeConfig();
    if (json.length != 2 ||
        !json.containsKey('googleWebClientId') ||
        !json.containsKey('advisorBaseUrl')) {
      return const WebRuntimeConfig();
    }

    final clientId = json['googleWebClientId'];
    final normalizedClientId = clientId is String ? clientId.trim() : '';
    final advisorBaseUrl = validatedAdvisorBaseUrl(json['advisorBaseUrl']);
    if (advisorBaseUrl == null) return const WebRuntimeConfig();
    return WebRuntimeConfig(
      googleWebClientId: _googleWebClientIdPattern.hasMatch(normalizedClientId)
          ? normalizedClientId
          : '',
      advisorBaseUrl: advisorBaseUrl.toString(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WebRuntimeConfig &&
      other.googleWebClientId == googleWebClientId &&
      other.advisorBaseUrl == advisorBaseUrl;

  @override
  int get hashCode => Object.hash(googleWebClientId, advisorBaseUrl);
}

typedef WebConfigFetcher = Future<http.Response> Function(Uri uri);

Future<WebRuntimeConfig> loadWebRuntimeConfig({
  WebConfigFetcher? fetch,
  Duration timeout = const Duration(seconds: 5),
}) async {
  try {
    final fetchConfig = fetch ?? (uri) => http.get(uri);
    final response = await fetchConfig(
      Uri.base.resolve('/app-config.json'),
    ).timeout(timeout);
    if (response.statusCode != 200) return const WebRuntimeConfig();
    return WebRuntimeConfig.fromJson(jsonDecode(response.body));
  } on Exception {
    return const WebRuntimeConfig();
  }
}
