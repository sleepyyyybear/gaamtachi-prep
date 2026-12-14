# Sign-in configuration

Google and Apple sign-in are configured outside Flutter's sign-in Dart defines. Mobile reads native build configuration; Flutter web reads a same-origin runtime document. The Advisor API origin is configured through the same native and web runtime mechanisms. Google OAuth client IDs and the API origin are public configuration, not secrets. Never put service-account keys or other credentials in a mobile setting or the web config response.

The Google **Web/server OAuth client ID** must be accepted by the Advisor backend's `GOOGLE_CLIENT_IDS` setting. Keep that audience aligned across mobile and web. Configure `ADVISOR_BASE_URL` to the Advisor API origin for each platform; production currently uses `https://gaamtachi-prep.pages.dev`.

## iOS

In Xcode, open `ios/Runner.xcworkspace` and set these user-defined settings on the **Runner** target for Debug, Profile, and Release (or supply them through the target's `.xcconfig` files):

| Build setting | Value |
|---|---|
| `GOOGLE_IOS_CLIENT_ID` | iOS OAuth client registered for the app's bundle ID, currently `com.gaamtachi.gaamtachi`. |
| `GOOGLE_WEB_CLIENT_ID` | Web/server OAuth client ID accepted by the Advisor backend. |
| `GOOGLE_IOS_REVERSED_CLIENT_ID` | The exact reversed callback URL scheme for the iOS OAuth client. |
| `APPLE_SIGN_IN_ENABLED` | `YES` to show Apple sign-in, or `NO` to hide it; the project defaults to `NO`. |
| `ADVISOR_BASE_URL` | Advisor API origin, currently `https://gaamtachi-prep.pages.dev`. |

`ios/Runner/Info.plist` substitutes these settings into `GIDClientID`, `GIDServerClientID`, the callback URL scheme, `GaamtachiAppleSignInEnabled`, and `GaamtachiAdvisorBaseUrl`. The iOS client ID and web/server client ID are distinct. If Apple sign-in is enabled, enable the **Sign in with Apple** capability for the Runner target as well. Rebuild and reinstall after changing build settings. Verify the callback scheme against the iOS OAuth client in Google Cloud.

Example Flutter release build (the OAuth settings above are supplied by Xcode):

```sh
flutter build ios --release
```

There is no Google, Apple, or Advisor URL `--dart-define` in this build.

## Android

Set `googleServerClientId` and `advisorBaseUrl` in `android/gradle.properties`. The Android Gradle build exposes both values through the native configuration channel; an unset or blank client ID leaves Google unavailable, and an unset or invalid Advisor URL uses the safe placeholder origin.

```properties
googleServerClientId=YOUR_WEB_SERVER_OAUTH_CLIENT_ID
advisorBaseUrl=https://gaamtachi-prep.pages.dev
```

Register the Android application ID (`com.gaamtachi.gaamtachi`) and the signing certificate fingerprints used by your debug/release builds with your Google OAuth setup. Apple sign-in is not available on Android. No Google or Apple sign-in Dart define is needed for `flutter run`, APK, or app bundle builds.

No Advisor URL Dart define is required for debug or release builds.

## Web runtime contract

The browser fetches `GET /app-config.json` from the same origin before initializing Google Sign-In or opening Advisor API connections. The response contract is:

```json
{"googleWebClientId":"123456789012-example.apps.googleusercontent.com","advisorBaseUrl":"https://gaamtachi-prep.pages.dev"}
```

The document contains the public Web OAuth client ID and Advisor API origin. Missing or invalid Advisor URL configuration falls back to the safe placeholder origin; an invalid client ID disables Google sign-in. Keep the checked-in `web/app-config.json` values appropriate for the static host, and do not include backend credentials.

Authorize the deployed web origin as a JavaScript origin for the Web OAuth client. The backend must also accept the ID as an audience through `GOOGLE_CLIENT_IDS`.

### Cloudflare Pages

Add `GOOGLE_WEB_CLIENT_ID` and `ADVISOR_BASE_URL` as **public variables** in the Pages project's production environment (and preview only when desired). `functions/app-config.json.ts` serves these values at `/app-config.json` with `application/json` and `no-store` headers. Missing or invalid values produce empty strings, not a server error.

This setting is separate from the Pages proxy bindings: `CLOUD_RUN_ORIGIN` is a variable and `GCP_SERVICE_ACCOUNT_KEY` is a secret used only by the `/v1/*` proxy. Neither proxy credential is returned in the config response. Continue deploying the Flutter output and the `functions/` directory together with Wrangler so Pages Functions are deployed.

Build the Flutter bundle without platform-specific defines; the API origin is delivered by `/app-config.json` at runtime:

```sh
flutter build web --release
npx wrangler pages deploy build/web --project-name YOUR_PAGES_PROJECT
```

### On-prem hosting

Serve a static file or endpoint at the exact same-origin path `/app-config.json`, with the same JSON shape as above and only the public `googleWebClientId` and `advisorBaseUrl` fields. For a static deployment, set both values in `build/web/app-config.json` after each Flutter build. Return `Content-Type: application/json`; `Cache-Control: no-store` is recommended when changing them. Do not put backend credentials or service-account data in this file. If the file is absent, unreachable, malformed, or contains an invalid Advisor URL, app startup continues with the safe placeholder origin.

The Flutter bundle is host-independent; both the Advisor API origin and Google OAuth configuration are supplied at runtime by the host.