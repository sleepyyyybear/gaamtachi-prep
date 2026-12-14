/// Safe fallback when the native or web runtime configuration is missing or invalid.
/// The Pages Function at /v1/* proxies these requests to the private Cloud Run service.
final Uri kAdvisorBaseUrl = Uri.parse('https://advisor.example.invalid');

Uri? validatedAdvisorBaseUrl(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return null;
  }
  return uri.replace(path: uri.path.replaceAll(RegExp(r'/+$'), ''));
}

Uri advisorBaseUrlFrom(Object? value) =>
    validatedAdvisorBaseUrl(value) ?? kAdvisorBaseUrl;

/// Builds a backend API URL while preserving any path prefix in the configured base URL.
Uri advisorApiUrl(String path, {Uri? baseUrl}) {
  final base = baseUrl ?? kAdvisorBaseUrl;
  return base.replace(path: '${base.path.replaceAll(RegExp(r'/+$'), '')}$path');
}

/// Enable only alongside ADVISOR_ROUTER_PROVIDER=google_decisions on the gateway.
const bool kAdvisorDecisionRouterEnabled = bool.fromEnvironment(
  'ADVISOR_ROUTER_ENABLED',
  defaultValue: false,
);
