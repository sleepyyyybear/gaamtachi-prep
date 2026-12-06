/// TODO(backend): the real host of the Advisor gateway. Shared by the phone and web builds.
final Uri kAdvisorBaseUrl = Uri.parse('https://advisor.example.invalid');

/// Public Google OAuth client ID used by Flutter sign-in builds.
const String kGoogleOAuthClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
