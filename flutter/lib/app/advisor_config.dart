/// TODO(backend): the real host of the Advisor gateway. Shared by the phone and web builds.
final Uri kAdvisorBaseUrl = Uri.parse('https://advisor.example.invalid');

/// Enable only alongside ADVISOR_ROUTER_PROVIDER=google_decisions on the gateway.
const bool kAdvisorDecisionRouterEnabled = bool.fromEnvironment(
  'ADVISOR_ROUTER_ENABLED',
  defaultValue: false,
);

/// Public Google OAuth client ID used by Flutter sign-in builds.
const String kGoogleOAuthClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
