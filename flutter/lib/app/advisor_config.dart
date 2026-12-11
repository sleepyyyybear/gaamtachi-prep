/// Set ADVISOR_BASE_URL to the Cloudflare Pages origin at build time.
/// The Pages Function at /v1/* proxies these requests to the private Cloud Run service.
final Uri kAdvisorBaseUrl = Uri.parse(
  const String.fromEnvironment(
    'ADVISOR_BASE_URL',
    defaultValue: 'https://advisor.example.invalid',
  ),
);

/// Builds a backend API URL while preserving any path prefix in ADVISOR_BASE_URL.
Uri advisorApiUrl(String path) => kAdvisorBaseUrl.replace(
  path: '${kAdvisorBaseUrl.path.replaceAll(RegExp(r'/+$'), '')}$path',
);

/// Enable only alongside ADVISOR_ROUTER_PROVIDER=google_decisions on the gateway.
const bool kAdvisorDecisionRouterEnabled = bool.fromEnvironment(
  'ADVISOR_ROUTER_ENABLED',
  defaultValue: false,
);

/// Public Google OAuth client ID used by Flutter sign-in builds.
const String kGoogleOAuthClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
