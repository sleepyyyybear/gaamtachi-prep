# Gaâmtachi app skeleton (Flutter)

Clickable screens on top of an event-sourced store, a clinical engine and a game engine.
Everything the user sees is replayed from an append-only event log.

## Run

    flutter create . --platforms=android,ios      # once: adds platform folders (web/ is already in the repo: do not add web here)
    flutter pub get
    flutter run                                   # opens an index of every screen
    flutter test                                  # engine and store tests
    flutter run -d chrome -t lib/main.dart        # the browser build (see "Web" below)

Needs Flutter 3.47+ (Dart 3.6+). Nunito loads through google_fonts on first run.
To work offline, bundle the font files and replace GoogleFonts in `lib/app/theme.dart`.

## Compiling and deploying on mobile devices

All commands are run from the `flutter/` directory.

### 1. Platform configuration

Run the repository's platform configurator script to apply required native configurations (Block Store, SQLCipher dependencies, notification receivers, permissions, background backup tasks, and iOS CloudKit/Info.plist entries):

```bash
python3 platform/apply.py
```

*(Optional) Generate launcher icons:*
```bash
python3 tool/make_icons.py
dart run flutter_launcher_icons
```

---

### 2. Android device

#### Prerequisites
- Android device running Android 6.0+ (API 23+).
- **USB Debugging** enabled: *Settings > About Phone > tap "Build Number" 7 times*, then go to *Settings > System > Developer Options > USB Debugging*.
- Connect phone via USB and allow USB debugging when prompted.

#### Run in development / debug mode
```bash
flutter devices                                # verify your device is listed
flutter run -d <device-id>                     # real app (lib/main.dart: SQLCipher, Keystore, real clock)
flutter run -d <device-id> -t lib/main_demo.dart # prototype app (in-memory demo with time-jump controls)
```

#### Build and install release APK
```bash
flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

*(For Google Play store upload, run `flutter build appbundle --release`).*

---

### 3. iOS device

#### Prerequisites
- macOS with **Xcode 15+** and **CocoaPods** installed.
- iPhone running iOS 13+ (on iOS 16+, enable **Developer Mode** under *Settings > Privacy & Security > Developer Mode* and reboot).
- Apple Developer account (free or paid) configured in Xcode.

#### Setup & CocoaPods
```bash
cd ios && pod install && cd ..
```

#### Signing & capabilities in Xcode (Required once)
1. Open the workspace (always use `.xcworkspace`, never `.xcodeproj`):
   ```bash
   open ios/Runner.xcworkspace
   ```
2. In the project navigator, select **Runner**, then configure both targets (**Runner** and **GaamtachiWidget**):
   - Under **Signing & Capabilities**, enable **Automatically manage signing** and choose your **Team**.
   - Ensure the Bundle Identifier is valid (e.g. `com.gaamtachi.gaamtachi` or your developer team bundle prefix).
3. On the **Runner** target, ensure required capabilities are enabled:
   - **iCloud** (CloudKit container enabled, e.g. `iCloud.com.gaamtachi.gaamtachi`)
   - **Sign in with Apple**
   - **Background Modes** (*Background fetch* and *Background processing*)

#### Run on connected iPhone
1. Connect your iPhone via USB, unlock it, and select **Trust This Computer**.
2. Run via Flutter CLI:
   ```bash
   flutter devices
   flutter run -d <ios-device-id>
   ```
   *Or select your physical device in Xcode and press `Cmd + R`.*
3. If running for the first time with a free account, trust the certificate on the device:
   *Settings > General > VPN & Device Management > Developer App > Trust*.

#### Build and install a release app on a connected iPhone
Use the device ID shown by `flutter devices`. The signing team and provisioning setup from the Xcode steps above must be configured first.

```bash
flutter devices
flutter build ios --release
flutter install --release -d <ios-device-id>
```

#### Build release IPA for TestFlight / Distribution
```bash
flutter build ipa --release
```
Upload via Xcode Organizer (*Window > Organizer > Archives*).

---

### 4. Running integration & E2E tests

#### Mobile device tests (IntegrationTest)

To run end-to-end integration tests directly on an attached mobile device:

```bash
# Test Home Widget interaction & sync
flutter test integration_test/home_widget_e2e_test.dart -d <device-id>

# Test full user journey
flutter test integration_test/app_e2e_test.dart -d <device-id>
```

#### Web Playwright E2E tests (`e2e/`)

The web build includes a comprehensive Playwright test suite (`e2e/`) verifying responsive layouts, local storage encryption, screen directory, and full BDD user journeys:

```bash
# 1. Build web
flutter build web --release

# 2. Serve the build locally on port 8080 (in one terminal):
python3 -m http.server 8080 -d build/web

# 3. Install dependencies and run tests (in another terminal):
npm install
npm test

# Run with interactive UI or headed browser:
npm run test:ui
npm run test:headed

# Run a specific test spec:
npx playwright test e2e/user-journey.spec.ts
npx playwright test e2e/storage-security.spec.ts
npx playwright test e2e/web-frame.spec.ts
npx playwright test e2e/wire-index.spec.ts
```

#### Web unit & widget tests (Flutter)

```bash
flutter test test/web_support_test.dart
```

## Structure

    lib/
      main.dart
      app/
        app.dart            MaterialApp, routes, StoreScope
        routes.dart         one route name per screen (generated)
        theme.dart          colours, spacing, radii, Nunito, buttons, nav
      domain/               pure Dart, no I/O
        events.dart         AppEvent, EventType, tags (clinical, game, journal)
        clinical_config.dart  clinical windows (signed config) + game parameters
        clinical_engine.dart  classify a dose, pet mood, 2-1-1 pre-dose window
        projection.dart     replay(log) -> coins, streak, freezes, journey, schedule, mission
        home_state.dart     resolveHome(): which Home the user sees
      data/
        event_repository.dart  EventRepository (SQLCipher in production), BackupClient contract
      services/             stubs with the production contract in comments
        safety_router.dart  red-flag check in front of every text and voice input
        pet_answerer.dart   retrieval answer in the pet's voice
        advisor_gateway.dart  cloud Advisor behind our gateway
      store/
        app_store.dart      AppStore: log, clock, projection, actions
        store_scope.dart    InheritedNotifier
      ui/
        kit.dart            shared widgets (WScaffold, WBtn, WCard, WRow, WChat, WInputBar, ...)
        pet.dart            Gaâmtachi drawn with CustomPaint (calm, happy, waiting)
        home_router.dart    one Home route -> resolved state screen
        wire_index.dart     list of all screens
        screens/*.dart      one <Board>Screen class per mockup board
    test/engine_test.dart
    tool/gen_screens.py     generator for screens/routes/app (edit the DSL, rerun)

## How a tap becomes state

1. A button runs an action on `AppStore` (for example `logDose()`).
2. The action appends one or more `AppEvent`s to the log (and the repository).
3. `Projection.replay` rebuilds coins, streak, freezes, journey, schedule and mission from the log.
4. `notifyListeners()` rebuilds the screens. The Home route re-resolves its state.

Streaks, coins and mood are never stored. Clinical rules sit in `ClinicalConfig`
(read-only to the game layer); game numbers sit in `GameConfig`.

## Interaction events

| Screen action | Store action | Event(s) appended | Tag |
| --- | --- | --- | --- |
| Create account | register() | accountCreated, consentChanged(backup) | clinical |
| Save pill / injection / 2-1-1 setup | startDaily / startInjection / startEvent | scheduleStarted | clinical |
| I took it | logDose() | doseTaken (due time; outcome is derived at replay) | clinical |
| I skipped | skipDose() | doseSkipped | clinical |
| Day closes with no log (clock) | _closeMissedSlots() | slotMissed | clinical |
| Pause / Start again / Stop | pauseSchedule / resumeSchedule / stopSchedule | schedulePaused / scheduleResumed / scheduleStopped | clinical |
| I got my injection | injectionDone() | clinicVisit, scheduleStarted | clinical |
| Start my plan (2-1-1) | planMission() | missionPlanned | clinical |
| I took it (mission) | missionTake() | missionPreDoseTaken, then missionStepTaken | clinical |
| Log an exposure | logExposure(ok) | exposureLogged(preDoseOk) | clinical |
| Step is late | missionLate() | missionOffPlan | clinical |
| Mood check-in | moodCheckIn() | moodCheckedIn (label only, never the words) | journal |
| Learning card | readCard() | learningCardRead | game |
| Buy | buySelected() | purchaseMade | game |
| Open the gift | openGift() | giftOpened | game |
| Send in Gaâmtachi chat | sendPet() | chatSent (channel, length, flag; never the text) | journal |
| Send in Advisor chat | sendAdvisor() | chatSent | journal |
| Agree to the Advisor | setConsent('advisor', true) | consentChanged | clinical |
| Any settings switch | setSetting(key, value) | settingChanged | clinical |

Demo-only shortcuts (`Prototype:` buttons) jump the clock, reset the demo or switch
internet off. They call `advance`, `resetDemo`, `toggleOnline` and are not product UI.

## Rules that are encoded

- One dose per slot. Skipped and missed are identical for streaks.
- On time (2 h) and mildly late (6 h) keep the streak. Moderately late (12 h) uses a freeze,
  or breaks the streak if none is left. Very late or missed breaks it, even with a freeze.
- Journey (days together) never resets. Coins never go negative. Pause keeps streak and journey.
- 2-1-1 rewards are capped each month. Any off-plan step puts the mission on hold and points to a clinic.
- A red-flag hit skips everything else and opens the help card.
- Advisor needs internet and consent, and receives a structured summary, not the log.

## Current implementation and release gates

The real app stores its event log in SQLCipher. Google sign-in is required before onboarding;
cloud backup is implemented but default-off behind `BACKUP_ENABLED`. Local Chat is available on
supported devices and begins model setup only when selected. Clinical numbers, coin amounts and
thresholds are starting values from the spec, and wording marked `[Wording for clinician review]`
needs review before launch.

Provider setup and real-device validation are still required for native sign-in, Drive/iCloud
backup, Block Store, notifications and model performance. The browser build has separate storage
and platform limitations described in [Web](#web-flutter-web-mobile-first).


## Feature 1: encrypted event storage

- `lib/data/sqlcipher_event_repository.dart`: SQLCipher database, one append-only `events` table. Triggers refuse UPDATE and DELETE; `clear()` is the only erase path (account deletion), with `secure_delete` and `VACUUM`. Inserts ignore duplicate ids, so restore and merge are idempotent. Order is integer microseconds: occurred, recorded, id.
- `lib/data/key_vault.dart`: 32 random bytes in the platform keystore (Android encrypted prefs, iOS this-device-only keychain). Not in device backups. The account backup is the restore path.
- Events now store instants in UTC plus the zone name and offset at the time.
- `AppStore`: writes are queued so stored order equals emit order; `hydrate()` loads and replays; `flush()` waits for writes; `clock` injects the device clock; `onClockTick()` closes missed slots on resume.
- `lib/main.dart` is the real app (encrypted log, device clock, no demo seed). `lib/main_demo.dart` is the clickable prototype: `flutter run -t lib/main_demo.dart`.
- Not tested on a device: the SQLCipher class needs an instrumented test (open, append, reopen, verify the file is unreadable without the key).
- Open: key loss on reinstall means the local log is gone until backup restore exists (Feature 2).


## Feature 2: local reminders

- `lib/services/reminder_planner.dart`: pure function from the projection to the notifications that should exist. Daily: one reminder per day for 7 days, plus a nudge 1h after the first two. Injection: 09:00 the day before and the day of. Supply: one low-stock reminder at 10:00 when 7 or fewer remain. Event-driven, paused, stopped, or switched off: nothing. After several days away the extra nudges stop; the daily one stays (the pet waits, it does not nag).
- Wording is neutral by default ("Time to feed your pet"; supply: "Pet food is running low"). No medicine, condition, or app purpose. The user can replace it on Privacy and reminders ("Save wording"); input is trimmed, one line, 60 characters.
- `lib/services/reminder_scheduler.dart`: interface, no-op, and a recording scheduler for tests.
- `lib/services/local_notifications_scheduler.dart`: `flutter_local_notifications` + `timezone`. Replaces all pending notifications on each sync and skips the call when the plan is unchanged. Inexact alarms on Android (no exact-alarm permission). Timezone is re-read on every sync, so travel is handled when the app resumes.
- `AppStore` recomputes the plan after every change, on resume, and on `hydrate()`. Deleting the account cancels all reminders.
- Not done yet (platform files are not in this repo): Android `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED` and the plugin receivers in the manifest; iOS notification delegate in AppDelegate. `requestPermission()` should be called from the setup flow after the explanation screen.
- Known limits: reminders can only be scheduled while the app has run recently enough to refill the 7-day horizon. A reminder that fires after the dose was logged on another device is not cancelled until that device syncs (Feature 3, backup).
- Placeholders: the 1h nudge, 7-day horizon, 7-pill threshold and the 09:00 and 10:00 times need product sign-off.


## Feature 3: encrypted backup and restore

> **Superseded by Feature 40.** The password, Argon2id, server and `HttpBackupClient` described here no longer exist.

Code in `lib/data/backup/`.

- **Key**: Argon2id(password, salt) gives 32 bytes (19 MiB, 2 passes, 1 lane, OWASP minimum; tune on a low-end phone). The salt is made on the phone and stored on the server, so a new phone can derive the same key. The key and chain position live in the platform keystore (`SecureBackupStore`), not in the event database.
- **Chunks**: new events are batched (200 per chunk), padded to 1 KiB, and sealed with AES-256-GCM. The associated data is the previous chunk's hash plus the chunk index, so dropping, reordering or splicing chunks fails to open. The server sees ciphertext only.
- **Chain**: `hash_n = sha256(hash_{n-1} || chunk_n)`. The server accepts an append only if it names the current head, so two phones cannot fork the log silently.
- **Sync**: pull chunks other phones added (merged by event id, so it is idempotent), then push what only this phone has. On a conflict it pulls again and retries (3 times). The store reloads when events arrive.
- **Enable**: works offline. The salt is checked against the server at the first sync; if another phone enabled backup first, the user is told to restore instead.
- **Restore**: password gives the key; a failure on the first chunk means a wrong password, a later failure means a damaged backup.
- **Timing**: uploads are queued with a random wait (1 to 20 minutes in `main.dart`) after a change and on app resume, so upload times do not mirror dose times. Only while the app is open; background upload (WorkManager / BGTaskScheduler) is not done.
- **UI**: sign-up password field now has a minimum (`kMinPasswordLength = 10`, placeholder). New screen **Restore my progress** (not in the mockup) behind "I already have an account". "Delete my backup" now deletes the server copy and the key on this phone; local data stays. Deleting the account also deletes the server copy.
- **Server**: `HttpBackupClient` documents a proposed API (salt, chunks, delete). No server exists yet. `main.dart` points at a placeholder URL, so backup will report "waiting for a connection" until sign-in and a backend are built.
- **No password reset**: forgetting the password means the backup cannot be opened. The sign-up text says so. Changing the password (re-key and re-upload) is not built.
- **Open decisions**: minimum password length; whether to offer a recovery code as a second way in (more convenient, but a second secret to lose); backup consent has no checkbox, it is implied by creating an account (legal/product).
- **Limits**: the server could hide the newest chunks (truncation) and the phone would not notice. Event ids and counts are visible through chunk sizes (padding only blurs this).


## Feature 4: safety router (English and Vietnamese)

Code: `lib/services/text_normalizer.dart`, `safety_rules.dart`, `rule_safety_router.dart`.

- **Where it runs**: in front of every typed or spoken message, offline, no model. This now includes the AI Advisor box, which skipped the check before. A flagged message opens the help card and never reaches the Advisor, even when offline or without consent.
- **Categories**: crisis, coercion/abuse, allergic reaction, warning symptoms, possible exposure (help card), and low mood (a warm line from Gaâmtachi, then the normal answer, no help card). When several fire, crisis > coercion > allergic > symptoms > exposure.
- **Languages**: the text is lowercased, accents are stripped, punctuation and stretched letters are cleaned, teen-speak is expanded (ko, hok, bcs), and Vietnamese phrases are mapped to canonical English tokens. One rule list covers both languages, with or without accents. Phrases that collide once accents are gone (từ từ = slowly, tự tử = suicide, sốt ruột = impatient, đánh giá = evaluate) are handled while the accents are still there. A message typed with no accents, like "tu tu", is NOT read as suicide, because it would fire on "slowly".
- **Matching**: a rule fires when a word from every group appears close together. Typos are tolerated on long words only (7+ letters).
- **Denials**: a direct "no / not / never / khong / chua" in front of the key word cancels a few rules ("condom didn't break", "no swelling"). It is never used for crisis or coercion, so "I'm not sure I want to live" still triggers. "Not sure if the condom broke" also still triggers.
- **Privacy**: the chat event stores the rule id and category, never the text.
- **Tests**: 48 phrases that must trigger, 19 that must stay quiet, priority, low mood, voice candidates, and the store. I also ran the same logic in a Python port to check them, since nothing here is compiled; run the Dart tests to confirm.
- **Policy**: a miss is worse than a false alarm, so rules are broad. Some everyday sentences will open the help card; the log of rule ids shows which rules to narrow.
- **Needs review before launch**: a clinician and a native Vietnamese speaker must go through every rule, add southern and northern slang, and add cases from real misses. The help card does not yet preselect the chip for the category.
- **Not done**: decomposed Unicode input (accents typed as separate marks), other languages, and the second net (similarity search and a small entity model) behind the rules.


## Feature 5: the pet answers from a vetted FAQ

Code: `lib/content/faq_entry.dart`, `faq_data.dart`, `lib/services/faq_retriever.dart`, `pet_answerer.dart`, `answer_verifier.dart`.

- **Source of truth**: 17 authored entries in English and Vietnamese. Every fact comes from this text; nothing is generated. 11 are `clinical`, 6 are `app` (how streaks, pause, coins, backup, reminders and deleting data work, taken from the product spec).
- **Review gate**: every clinical entry is a placeholder (`reviewed: false`). The real app (`seedDemo: false`) loads only reviewed entries, so until a clinician writes or approves them it answers "I don't know that one yet" for medical questions. The prototype loads drafts and labels each one "[Draft, not clinician-reviewed]". A test fails if a clinical entry is marked reviewed by mistake.
- **Finding the answer**: words are cleaned the same way as in the safety router (accents, spelling, Vietnamese mapped to English tokens), filler words are dropped, and each entry is scored by how much of the question's meaning (weighted by how rare each word is) it covers. At 60% or more the pet answers; from 35% it asks "Did you mean: ...?" and shows the closest question; below that it says it does not know and points to the AI Advisor and the clinic.
- **Safeguards**: if the top two entries are about different topics and nearly tied, the pet asks instead of guessing. A question with one common word ("pills") only gets a suggestion; one word that belongs to a single entry ("alcohol", "pause") can answer. Generic words (time, day, help, thanks) never count.
- **Language**: the answer follows the question's language (accents or common Vietnamese words), with an app-wide default for typed-without-accents text.
- **Order**: the safety router still runs first, so a flagged message goes to the help card, not the FAQ.
- **Verifier**: `AnswerVerifier` checks that numbers and the amount of negation are unchanged. It is not used yet, because the text is shown as written. It is there for the day a small model is allowed to reword answers in the pet's voice.
- **Checked**: the matching logic was run in a Python port against 24 questions that must answer from the right entry and 12 that must not. The Dart tests in `test/faq_test.dart` repeat them; please run them.
- **Not done**: the clinical answers themselves (clinician work); this FAQ path remains lexical and does not use vector similarity. The separate local Chat path uses EmbeddingGemma 2 with the Zvec knowledge bundle; a source card in the chat bubble (`sourceId` is returned but the chat does not show it yet); spelling fixes inside the FAQ search.


## Feature 6: clinic list and hotline (works offline)

Code: `lib/domain/clinic.dart`, `lib/content/clinics_seed.dart`, `lib/data/clinic_directory_service.dart`, `lib/services/phone_dialer.dart`, `WClinicList` in `lib/ui/kit.dart`.

- **One fixed list for everyone**: no search, no location, no account. The phone fetches one URL with a plain GET (no token, no cookies, no query), so the request says nothing about the person. The list holds a hotline and up to 300 clinics (name, district, hours, phone, and which of PEP, PrEP, HIV test each offers).
- **Always something to show**: the order is the cached list, then the built-in placeholder list that ships in the app. The help card therefore works on the first launch with no connection. The built-in list uses the mockup placeholders (`[CLINIC NAME]`, `[HOTLINE NUMBER]`) until real data exists, and the screen says "Last updated [DATE]".
- **A bad update can never replace a good list**: the parser rejects the whole list on any problem (not JSON, bad version or date, no hotline, empty or duplicate ids, text too long or with control characters, phone numbers that are anything other than digits with a leading + and simple separators). A list with a lower version than the one on the phone is refused (no rollback). The cache is written to a temp file and renamed.
- **Refresh**: at most once a week, only when online, in the background, on start and on app resume. A failed fetch changes nothing. Unknown service names are ignored so the backend can add new ones later.
- **Out of date**: a real list older than 90 days shows "This list may be out of date. Call the hotline to check."
- **Calling**: the hotline buttons (help card, clinic screen, exposure screen) and each clinic's button open the phone's dialer with the number filled in; the user presses call. The dial string is cleaned to digits and a leading +. Placeholders have no digits and do nothing. Nothing is written to the event log.
- **Platform setup (outside Dart)**: Android 11 and later needs a `<queries>` entry for the `tel` scheme in AndroidManifest.xml; iOS needs `tel` under `LSApplicationQueriesSchemes` in Info.plist.
- **Needs from you**: the real hotline number and the first clinic list, the URL for the published list, and a review of who may publish it. The signed-configuration feature should later sign this list too, so a changed server response cannot send people to a wrong number.
- **Not done**: the help card still shows only the "possible exposure" text for every chip; it should switch its content and preselect the chip by the safety category.


## Feature 7: the first-run flow (sign-up and set-up)

Code: `lib/domain/setup_validation.dart`, form widgets at the end of `lib/ui/kit.dart`, set-up actions in `AppStore`, screens in `lib/ui/screens/onboarding_setup.dart` (regenerated from `tool/gen_screens.py`).

- **Sign-up**: alias required (1 to 40 characters). With backup on, the password needs 10 or more characters and is typed twice, because a forgotten password cannot be reset. Mistakes show as a short message and nothing is saved. Creating the account records backup consent, starts backup, and wipes the typed password from memory.
- **What you take is remembered**: the three options now set the choice, and Continue goes to the matching screen (pill, 2-1-1 or injection). Before, it always went to the pill screen.
- **Real pickers instead of free text**: a time picker for the dose time (stored as 24-hour HH:mm, shown in the phone's style) and date pickers for injection dates. Before, "8:00 pm" was typed and a typo silently became 8:00 pm anyway. Colour and shape chips are kept; pill count takes digits only.
- **Checks before saving**: pill count 1 to 365; nickname up to 30 characters; last injection not in the future; next visit today or later, after the last injection, within a year; the 2-1-1 screen needs the confirmation box ticked. A message explains the first problem.
- **Switches now do something**: "Remind me before the visit" controls the injection reminders. "Remind me to test for HIV about every 3 months" schedules one reminder 90 days after starting (or after the last test), repeats daily for up to two weeks if overdue, then stops. `logHivTest()` restarts the clock; no screen calls it yet.
- **Notifications**: the set-up screens say that the phone will ask to allow notifications, and saving then asks. The answer is saved as a setting.
- **First day is not "missed"**: if you set 8:00 am at 8:05 pm, today's earlier slot is not counted as late or missed. Home shows the next dose as upcoming.
- **Prototype buttons** are hidden in the real app; they show only in the clickable prototype.
- **Injection default**: after "I had my injection", the next visit is set one standard interval away. That interval (60 days) is a placeholder in `ClinicalConfig` for clinician review.
- **Checked**: the form rules and reminder timing are covered in `test/setup_test.dart`. Please run the tests; nothing here is compiled.
- **Not done**: the app is English only (the form messages are in the validator and move to translation files later); "edit my schedule" after set-up (My PrEP) still uses the old placeholder screen; no Vietnamese time or date formats beyond what the phone's locale provides (the app does not yet declare Vietnamese for the pickers).


## Feature 8: editing the schedule (My PrEP)

Code: `scheduleEdited` event (`lib/domain/events.dart`, `projection.dart`), edit actions in `AppStore`, `lib/ui/my_prep_router.dart`, and three new screens (Edit your pill, Edit your injection, Edit 2-1-1) in `lib/ui/screens/schedule.dart`.

- **My PrEP shows the real schedule**: "Daily pill · 8:00 pm" with the pill's nickname, colour, shape and pills left; "Injection · next visit Nov 1"; or "Pills around sex (2-1-1)". Before, the text was fixed. The route shows the paused page when the schedule is paused.
- **Edit opens filled in** with the current values, for the right regimen: daily (nickname, colour, shape, time, pill count), injection (next visit date and the reminder switch), 2-1-1 (pill count and the test-reminder switch). The text fields now start with their saved value. The same checks as set-up apply.
- **One new event, `scheduleEdited`**, instead of restarting the schedule. It changes only the details. It never changes the status, the streak, the days together, or when you were last seen. Editing while paused keeps it paused.
- **Changing the dose time cannot hide a missed dose.** Before the edit is saved, any dose that is already late is closed as missed. The new time then counts from the next dose, so the earlier slot is not called late (the same rule as the first day).
- **The reminders follow**: a new time, pill count or switch changes the next reminder plan straight away.
- **"Change the time first"** on the Start again screen now opens the edit screen. "Change what I take" still goes through set-up, because a different regimen is a different schedule and a clinic should be involved.
- **Pill count** is set by editing it (it is the number you have now, not an amount to add). Doses logged afterwards count it down.
- **Checked** in `test/schedule_edit_test.dart` (title and detail text, filled-in forms, checks, streak and journey untouched, paused stays paused, missed dose not hidden, replay gives the same result). Please run the tests; nothing here is compiled.
- **Not done**: a quick "I picked up more pills" button on Home; editing the date of the last injection; a history of past changes for the person to see.


## Feature 9: signed clinical settings and a signed clinic list

Code: `lib/security/signed_envelope.dart`, `lib/security/trusted_keys.dart`, `lib/domain/clinical_config.dart` (bounds, parsing), `lib/domain/clinical_timeline.dart`, `lib/data/clinical_config_service.dart`, `lib/data/clinic_directory_service.dart`, publisher tool `tool/sign_payload.py`.

Why: the clinical numbers (how late is "on time", PEP window, injection interval) and the clinic phone numbers must come from the clinical team, and nobody else. A server mistake, a stolen server or a man in the middle must not be able to change them. So both files are signed offline and the app checks the signature.

- **File format**: `{"keyId", "payload", "signature"}`. The payload is base64 of JSON `{type, version, issuedAt, effectiveFrom?, expiresAt?, data}`. The signature is Ed25519 over `gaamtachi-signed-v1\n` plus the exact payload bytes, so formatting does not matter and a signature made for something else is not valid here.
- **Purpose-bound**: `clinical-config` and `clinic-directory` are not interchangeable. The clinic file's own `version` must equal the signed version.
- **Only goes up**: a lower version than the one on the phone is refused; an equal one changes nothing.
- **Fail closed**: `kTrustedKeys` is empty on purpose. Until a public key is pasted in, no signed file is accepted and the built-in settings and clinic list stay in force.
- **Clinical settings are strict**: every number must be present, a whole number of minutes, inside hard bounds and in a sensible order (for example, mild-late limit above the on-time window; follow-ups rising and within 14 days). The file must also name the guideline, reviewer and review date. Anything else is rejected whole.
- **Applies from receipt, not backwards**: a new setting starts at the moment the phone got it (or later, if the file says so), never earlier. A `ClinicalTimeline` keeps every accepted setting with its start time, and replay judges each past event by the settings in force then. A published change cannot rewrite anyone's streak.
- **Stored copies are checked again** on every start. A file edited on the phone is ignored. Expiry is checked on download only, so an old accepted file keeps working offline.
- **Refresh**: at most weekly, only online, best effort, never blocks the app.

### Publishing

```
pip install cryptography
python3 tool/sign_payload.py --generate-key --key-file signing.key      # once; prints the Dart list for trusted_keys.dart
python3 tool/sign_payload.py --key-file signing.key --key-id k1 --type clinical-config --version 1 \
    --input config.json --expires-in-days 365 --output clinical-config.signed.json
python3 tool/sign_payload.py --verify clinical-config.signed.json --public-key <hex> --type clinical-config
```

`config.json` is the shape produced by `ClinicalConfig.toData()` (all keys required). Host the signed files at the two URLs in `lib/main.dart` (placeholders). Each publication needs a higher `--version` than the last.

### Who signs what
Clinical settings: only after the clinical reviewer signs off; the file's `reviewedBy` and `reviewedOn` must say so. Clinic list: after someone has phoned each listed number.

- **Checked**: `test/signed_test.dart` (includes a file made by the Python tool, so both sides agree byte for byte), `test/config_service_test.dart`, and the signing cases in `test/clinic_test.dart`. Please run the tests; nothing here is compiled. The Python tool was run and its output verified independently.
- **Not done**: key custody and rotation procedure (the app already accepts two keys at once for rotation); no revocation list (publish a higher version instead); the device clock is trusted for expiry and the weekly timer; the in-app settings screens do not yet show which settings version is in force.


## Feature 10: the Help card follows what was detected

Code: `lib/content/help_topics.dart` (the fixed text), `WHelpCard` at the end of `lib/ui/kit.dart`, `callEmergency` / `takePendingHelpTopic` in `AppStore`, Help screen in `tool/gen_screens.py` (regenerated).

- **Right card, first time**: when Pet Chat or the Advisor's non-crisis local checks send someone to Help, the card opens on the matching topic: possible exposure, warning symptoms, allergic reaction, or pressure/abuse. A crisis from Advisor Chat is handled by the gateway instead. Before, the card always opened on "exposure", even for someone who had just written about hurting themselves. The topic comes from the safety category, never from the message text.
- **Plain tap on Help** still opens on the first topic. The pending topic is read once and cleared, so an old flag cannot show up on a later visit. Low-mood messages still get the warm line and no card.
- **Chips switch the topic by hand**, so a wrong guess costs one tap.
- **Each topic has its own buttons**:
  - exposure: hotline, clinic list;
  - symptoms and allergic reaction: emergency services, hotline, clinic list;
  - crisis: emergency services and hotline (no PEP clinic button, as it does not fit);
  - pressure or abuse: emergency services, hotline, clinic list, and "Hide the health screens" (opens the pet-only room).
- **Emergency call** dials `kEmergencyNumber` (115 for Vietnam, to be confirmed). One tap opens the dialer; nothing is logged.
- **Text is fixed and unreviewed.** Every topic is `reviewed: false` and a note says so in the prototype. These wordings need a clinician (and, for crisis and coercion, a counsellor) before launch. Nothing is generated by AI.
- **Checked**: `test/help_topic_test.dart` runs every safety test phrase through the store and checks it lands on the right topic (read once), the Advisor path, the emergency dialer, and the card itself (opens on the flagged topic, chips, buttons present or absent). Please run the tests; nothing is compiled.
- **Not done**: the "Check on me tomorrow" switch still does nothing (and may not suit the abuse topic); the crisis topic has no local crisis line, only the hotline and emergency number; a safety event is not recorded when the card opens; the topics are English only.


## Feature 11: "I picked up more pills"

Code: `SetupValidator.morePills`, `beginAddPills` / `addPillsError` / `addPills` in `AppStore`, the `supplyUpdated` case in `lib/domain/projection.dart`, new screen "I picked up more pills" in `lib/ui/screens/schedule.dart` (generated), links on Home.

- **One tap from Home**: a link "I picked up more pills" on Home (dose due), the late-dose Home, the missed-day Home and the 2-1-1 Home. It opens a small form with the current count and one number to type: how many you got.
- **It adds, it does not replace**: typing 30 with 5 left gives 35. The same check as set-up applies (a whole number, at least 1, at most 365 in total). To correct a wrong total, use Edit in My PrEP.
- **One event, `supplyUpdated`**, with `added` (and the new total for anyone reading the log). The count is rebuilt from `added`, so event order can never lose or double a pill. Old absolute updates still replay.
- **The low-supply reminder follows**: once there are more than 7 pills, the next reminder plan no longer contains it.
- **Streak, coins and journey are untouched.**
- **Checked**: `test/supply_test.dart` (validator, adding, bad number, doses counting down, replay, reminder removal). Please run the tests; nothing is compiled.
- **Not done**: no link on the injection Home (no pill count there); no history of pickups; the Home "Supply left" box still says "days" while it counts pills.


## Feature 12: logging an HIV test

Code: `SetupValidator.testDate`, `beginLogTest` / `logTestError` / `saveTest` / `nextTestReminder` in `AppStore`, `hivTestDone` in `lib/domain/projection.dart`, new screen "I had an HIV test" in `lib/ui/screens/schedule.dart` (generated).

- **Where**: a link "I had an HIV test" on My PrEP (and its paused version) and on the 2-1-1 Home. It opens a form with a date picker (today by default), a switch "Remind me to test again in about 3 months", and a "Find a clinic" link.
- **What saving does**: records one `hivTestDone` event, which restarts the 3-month reminder clock (`logHivTest` existed since Feature 7 but nothing used it). If the switch was changed it also saves that (the same `scheduleEdited` event as editing). The confirmation says when the next reminder is due.
- **No result, on purpose**: the app never asks for or stores the result of a test. The event holds only the date. A result is the most sensitive thing in the app and there is nothing the pet should do with it.
- **Date rules**: today or earlier, within the last year. A test for an earlier day is dated to that day (noon); today's is dated now. Logging an older test after a newer one never moves the clock back.
- **Untouched**: streak, coins, journey, schedule status.
- **Works before a schedule exists**, and then changes nothing else.
- **Checked**: `test/hiv_test_log_test.dart`. Please run the tests; nothing is compiled.
- **Not done**: a list of past tests; a link on the daily-pill and injection Home screens (reachable through My PrEP); the explanatory text is a draft for clinician review.


## Feature 13: Vietnamese

Code: `lib/l10n/tr.dart` (the lookup), `lib/l10n/l10n.dart` (rebuild on language change), `lib/l10n/vi.dart` (**generated**), `tool/l10n/vi_*.py` (the translations you edit), `tool/check_l10n.py`, `WLanguagePicker` in `lib/ui/kit.dart`.

- **How it works**: every visible English string in the code is a key. `tr('Saved')` returns the Vietnamese line when the app is in Vietnamese, otherwise the English. A line with no translation shows in English, so a gap never blanks a screen. Values go in `{name}` slots, so Vietnamese can reorder them: `tr('{n} pills left', {'n': 5})` gives "Còn 5 viên".
- **Widgets translate at the last moment** (titles, buttons, notes, chips, rows, fields, tooltips, navigation). That keeps stored values canonical: a chip saved as "Blue" is stored as "Blue" even when it shows "Xanh dương", so events and backups do not depend on the language.
- **What the person types is never translated.** Chat messages from "me" are shown as typed. Gaâmtachi's fixed lines and the pet's answers are translated; the pet's FAQ answers were already bilingual and follow the language of the question.
- **Choosing the language**: Settings → Language (English / Tiếng Việt). It is saved as a setting event, so it comes back on a new phone. On first start the phone's language is used if it is Vietnamese. Switching rebuilds the app in place.
- **Also translated**: form messages, status text, the backup messages, the help topics (including crisis and abuse), reminder texts (notification wording follows the language when the plan is made), dates ("23 thg 10"), and the date and time pickers (Vietnamese locale is now declared with `flutter_localizations`).
- **Adding or changing text**: write the English in the code, run `python3 tool/check_l10n.py` to list what is missing, add the line in a `tool/l10n/vi_*.py` file, then run it with `--write` to regenerate `lib/l10n/vi.dart`. The check also fails on a line whose `{values}` differ from the English.
- **Review needed**: all Vietnamese is a first draft by the assistant. Every clinical, safety and consent line needs a Vietnamese-speaking clinician and counsellor, and the whole app a native speaker's pass for tone (for example "mình" for Gaâmtachi and "bạn" for the person).
- **Checked**: `test/l10n_test.dart` (lookup, fallback, matching values in every line, safety text exists, store and widgets follow the language, typed text untouched) and `tool/check_l10n.py` (569 keys, none missing). Please run the tests; nothing is compiled.
- **Not done**: iOS and Android need the two languages listed (`CFBundleLocalizations`, `resConfigs`) once the platform folders exist; the demo chat lines, the screen index and developer-only buttons stay English; some counts still read oddly ("Supply left: 9 ngày" counts pills, an old wording issue); the notification permission prompt and the phone dialer use the phone's own language; the FAQ's own Vietnamese content has not been reviewed by a clinician either.


## Feature 14: Android and iOS setup, and hiding the app

Code: `platform/apply.py`, `platform/android/*`, `lib/services/privacy_screen.dart`, `WPrivacyCover` in `lib/ui/kit.dart`, `hideOnLeave` in `AppStore`, the lifecycle cover in the generated `lib/app/app.dart`.

The repo has no `android/` or `ios/` folder: those are made by `flutter create`. Everything the app needs on top is applied by one script.

```
python3 platform/apply.py --create     # runs `flutter create --project-name gaamtachi --org com.gaamtachi --platforms android,ios .` if needed, then patches
python3 platform/apply.py              # later runs change nothing that is already done
flutter pub get && flutter test
```

Tested here against hand-made copies of the usual generated files (Groovy and Kotlin gradle, old and new style), not against a real `flutter create` output. If your Flutter version generates something different, the script says what it could not do and prints the lines to add by hand. Check `git diff` before the first build.

- **Android**: notification permission and the boot/scheduled receivers (reminders survive a restart); core-library desugaring (needed by the notifications plugin); minimum Android 6 (the encrypted storage needs it); the `tel:` query so the dialer opens on Android 11+; **no Google cloud backup** of the app's data (`allowBackup=false`: the encrypted database and its key must not be copied around by the system); Android 13+ per-app language list (English, Vietnamese); a plain paw status-bar icon `ic_stat_notify` instead of the launcher icon, so a reminder does not name the app; and a small `MainActivity` change for hiding (below).
- **iOS**: the notification delegate line in `AppDelegate.swift`; `Info.plist` with the display name, languages (en, vi), the `tel` query, portrait only; iOS 13 minimum in the `Podfile`. No usage-description strings are needed (no camera, microphone, location or contacts are used by the app code; the mic button is a placeholder until the speech feature).
- **"Hide the app when I leave it"** (the Settings switch, on by default) now works. Android: the window is marked secure, so the recent-apps picture is blank and screenshots and screen recording are blocked while it is on (this includes the person's own screenshots; turning the switch off allows them). iOS: when the app stops being in front it draws a plain paw screen over everything, which is what the system picture is taken from. A system dialog (like the notification permission prompt) also briefly shows the cover; that is expected.
- **Decisions in the script header**: application id (`com.gaamtachi.gaamtachi`), the name under the icon (`Gaâmtachi`; a more neutral name is a privacy choice), minimum versions.
- **Checked**: `test/privacy_test.dart` (setting default, the phone is told only on change, no crash without native code, the cover shows no text) and the script run on fake projects, twice, for idempotence. Please run the tests; nothing is compiled.
- **Not done**:
  - A launcher icon: the default Flutter icon is still there until you provide artwork (`flutter_launcher_icons` is the usual tool). A neutral icon matters for the same privacy reason as the name.
  - Signing and release builds (keystore, provisioning profiles, bundle ids registered).
  - Store paperwork, including the encryption export declaration (`ITSAppUsesNonExemptEncryption`): the app uses strong encryption, so this needs a decision from whoever publishes it.
  - Whether the lifecycle cover is effective on every iOS version, and the iOS app-switcher picture, needs a test on a real device.
  - Exact-alarm reminders: they are inexact on purpose (a few minutes of drift), so no special alarm permission is requested.


## Feature 15: the AI Advisor connection

Code: `lib/services/http_advisor_gateway.dart`, `advisor_redactor.dart`, `sendAdvisor` and `advisorQuestionsLeft` in `AppStore`.

The app talks only to our own gateway, never to an AI vendor. Before this the Advisor was a stub that always returned a placeholder.

**The contract** (for whoever builds the gateway):

```
POST {baseUrl}/v1/advisor/ask        Authorization: Bearer <token>   (optional for now)
{ "schema": 1, "question": "<redacted>", "summary": { "streak": 12, "regimen": "daily", "language": "vi" } }
-> 200 { "answer": "...", "citations": [ { "title": "WHO PrEP guideline", "version": "2025" } ], "usage": { "remaining": 29, "total": 30 } }
   401/403 consent or auth   429 monthly cap   400/422 question refused   5xx server
```
`usage` is included for generated answers; fixed nonmedical routes omit it.
The gateway should check consent again, add retrieved guideline text, call the model, and log events and errors without message text. The app validates the response structure but does not screen generated answer content; see [the output-guard removal note](../docs/advisor_output_guard.md).

**On the phone, in order:**
1. Local safety checks route non-crisis red flags to Help before sending. Crisis questions are sent to the gateway after redaction; its optional Decision 1 router can route suicidal intent to Help, and the backend has a deterministic urgent-question check before answer generation.
2. Consent and internet are checked on the phone. The monthly cap is enforced by the backend, not by a local preflight check.
3. The question is **redacted**: phone numbers and long digit runs, emails, links, @handles, full dates, and any name the app knows (the pill nickname, the alias, clinic names; whole words of 3+ letters only). Ordinary numbers such as "72 hours" and "2-1-1" stay. Cut to 500 characters. The person's own message stays as typed in the chat.
4. Sent with a small summary only: streak, regimen name, language. Never the dose log, journal or events.
5. The app checks the response structure, then displays the generated answer and its citations without a client-side content guard. The upstream model/gateway is responsible for answer safety; this does not establish that the answer is medically correct.
6. The reply shows as "AI: … · Source: …". While waiting there is a "Thinking…" line; a second question is ignored until the first finishes.

**Failures are kind and cost nothing**: offline or slow (25 s), cap reached, refused, server trouble, bad answer, each with its own line in English and Vietnamese. Only questions that really reached the server count against the monthly limit (a rejected answer does count, as it was used). The chat event records the length, rule, and `sent: true/false`, never the text.

**What changed on screen**: the consent card says an online question, including potentially sensitive or crisis content, is sent to the Advisor gateway after redaction; Google also receives it for classification only when cloud Decision 1 routing is enabled. It asks people not to type their name or where they live, because the app cannot spot a name it has never seen. "Questions left this month" uses the server's remaining/total counter after a generated answer and a local estimate until then.

- **Checked**: `test/advisor_test.dart` (redaction, every status code, timeout, malformed bodies, request shape and token, store flow, quota and month rollover, busy re-entry, event contents, Vietnamese). Please run the tests; nothing is compiled. The redaction rules were also run in a Python port.
- **Not done**:
  - The gateway itself and the real URL (`lib/main.dart` has a placeholder), and the auth token (no provider yet; a per-install token from the secure store is the natural choice).
  - Streaming answers.
  - "That helped" and "Flag for human review" are still placeholders.
  - "What the Advisor remembers" is still a mock.
  - Before the first generated answer in a month, the displayed count is only a local estimate; the backend remains authoritative for allowing or refusing a question.
  - Redaction cannot catch a name or place the app has never seen; a second model-based check could be added later.


## Feature 16: "My history and settings"

Code: `lib/domain/history.dart` (the lists and `ConfigInfo`), `WMyData` in `lib/ui/kit.dart`, getters in `AppStore`, new screen "My history and settings" (Settings → My PrEP section).

A read-only screen that shows what the log already holds:

- **Clinical settings in force**: either "Built-in settings" with a warning that no clinician has signed them off yet, or the signed set's version, when it started on this phone, its source, who reviewed it and when. If a newer set has been accepted but has not started, it shows "Next: v4, from …". A line explains that new settings only count from the day they arrive and past doses keep their old rules (Feature 9).
- **Clinic list**: built-in or version number, the "last updated" line, and a warning when it is still the placeholder list.
- **HIV tests you logged** and **Pill pickups you logged**: newest first, up to ten, then "and N earlier". A test logged later for an earlier day shows on that day. Each list has a button to log a new one. Only dates and counts are shown; results are never asked for or stored.
- Dates now carry the year ("Oct 13, 2026" / "13 thg 10, 2026").
- **Checked**: `test/history_test.dart` (ordering, backdated tests, bad dates, which events count as pickups, built-in vs signed settings and the "next" set, the screen in English and Vietnamese, the ten-line limit). Please run the tests; nothing is compiled.
- **Not done**: no list of doses or of earlier settings versions (the timeline keeps them, the screen shows only the current and next); no way to delete or correct a past entry (the log is append-only; a correction event would be a separate feature); a person looking at this screen on a shared phone would learn their test dates (the app lock and the hide-the-app setting protect it).

## Feature 17: voice input (speech to text)

The mic button now really listens. Words appear live on the listening screen; **Stop** puts them in the chat box. Nothing is sent until the person presses Send, and they can edit first.

- `lib/services/speech_recognizer.dart`: the only file that touches the `speech_to_text` package (`^7.0.0`). The package calls (`initialize`, `locales`, `listen`, `SpeechListenOptions`, `alternates`) were written from the docs and **not compiled**. If a name differs in the version you get, fix it in this one file.
- **On the phone only.** `onDevice: true`. If the phone has no offline pack for English or Vietnamese the screen says so and offers typing. There is no quiet fallback to an online service.
- **Safety:** the recognizer's other guesses are checked too, so a red flag in the second guess still opens the Help card. Once the person edits the text, only the edited text is checked. The guesses are forgotten after one send.
- **Privacy:** sound is never stored. Spoken words are not stored in events (only length, rule and category, as before). The chat event is marked `voice`. The mic closes when the screen closes, on Cancel, and when the app goes to the background.
- **Permissions:** `platform/apply.py` adds `RECORD_AUDIO`, the Android recogniser query, and the iOS microphone and speech texts (English and Vietnamese). Re-run it once; it is safe to repeat.
- New store parts: `startListening`, `stopListening`, `cancelListening`, `voiceStatus`, `voiceText`.
- Fixed a latent compile error in the listening bar (`const` with `context.tr`).
- Tests: `test/voice_test.dart` (not run).

**Needs from you:** a real-phone check in both languages, since offline Vietnamese packs vary by phone. The permission texts are drafts.

## Feature 18: take back a mistaken test or pickup

In "My history and settings" each HIV test and pill pickup has **Take back**. It asks once; for a pickup it says how many pills there would be left. To fix an entry: take it back, then log the right one.

- The log is never edited. A new `entryRemoved` event points at the old one (`replaces`). Replay (`Projection.replay`) and the history lists both skip the old event, so the pill count and the next-test reminder go back as if it never happened.
- Only HIV tests and pill pickups can be taken back (`isRemovable`). A recount, a dose, a schedule change, or a removal cannot. A second removal of the same entry does nothing. A removal that points at a missing event is ignored.
- Nothing personal is stored in the removal event: only which entry it points at.
- Taking back a pickup can lower the count below what doses already used. The count stops at zero, and the screen shows the new number before the person agrees.
- Because `entryRemoved` is a new event type, a phone running an older build would not understand it. Fine for now (nothing is released); matters once real people have data.
- Tests: `test/correction_test.dart` (not run).

**Not done:** correcting the date of an entry in one step (it is take back + log again), and taking back a dose or a mood check-in.

## Feature 19: Home "Supply left" box

The box said "12 days" while counting pills. It now says "12 pills" ("1 pill") and the line under it follows the count: "Enough for now", "Refill soon" (7 pills or fewer) or "None left". The 7 is a draft number (`AppStore.refillSoonPills`). It should come from the clinical settings once a clinician chooses it. The box does not guess how many days are left, because that depends on the regimen.

Tests: `test/supply_box_test.dart` (not run).

## Feature 20: "Check on me tomorrow"

The switch on the Help card now works. It is **off** until the person turns it on. On: one local notification the next morning at 10:00 (`AppStore.checkInHour`). The wording is fixed and says nothing about why ("Gaâmtachi is thinking of you" / "Come and say hi when you are ready."), so it is safe on a lock screen. Off, or once it has been sent, the switch goes back off.

- It is not tied to the schedule: it works when there is no schedule, or when paused or stopped. It is not switched off by "reminders on this phone" being off, because the person asked for it.
- It lives in the log as one `settingChanged` event (`checkIn`: true or false). No reason, no text.
- The time of day is a draft. The wording is for the counsellor and the Vietnamese reviewer.
- Tests: `test/check_in_test.dart` (not run).

## Feature 21: first-run walkthrough

After "Create account" the person sees three short screens (what stays on the phone; nothing is sent without asking; private when you need it), then Home. **Skip** is on the first two. It is not shown after "I already have an account" (restore goes straight to Home). It can be opened again from Settings, "How Gaâmtachi works".

- No event is logged for it and nothing is remembered: it only follows registration.
- The text is a draft. Check each sentence against what the app really does before release (sign-in is required; cloud backup is separately gated by `BACKUP_ENABLED`; the Advisor needs separate consent; the app is hidden when leaving, unless switched off in Privacy). The Vietnamese is a draft.
- Tests: `test/intro_test.dart` (not run).

## Feature 22: PIN lock

Settings → Privacy and reminders → **PIN lock**. A 4 to 6 digit PIN covers the whole app when it opens and when the person comes back after more than 30 seconds away (`AppStore.lockGrace`; short enough to matter, long enough for a call to the hotline). "Unlock (PIN)" in the pet-only room locks the app too.

- **Stored safely:** only a salted hash (PBKDF2, 60,000 rounds) in the phone's keystore, this device only. Never in the event log, never in the backup. See `lib/services/pin_guard.dart`.
- **Wrong tries:** 5 free tries, then waits of 30 s, 1 min, 2 min ... up to 30 min. The wait survives closing the app.
- **Weak PINs refused:** same digit repeated and simple runs (1234, 4321).
- **Help without a PIN:** the lock screen has the emergency and hotline buttons.
- **Forgot the PIN:** "Erase this phone and start again" wipes this phone only. The online backup stays, and the person brings everything back with their password. A person who finds a locked phone could use this to wipe it. They get a blank app, not the data.
- **Honest limits:** this keeps people out of an unlocked phone. A 4 to 6 digit PIN is weak against someone who can read the phone's storage; the real protection of the data is the password. The text in Settings says so.
- **Not done:** the "second PIN that opens the pet-only room" is not built (the old placeholder rows are gone). The pet-only room is still only a different screen, not a different set of data.
- Needs `loadPin()` at start (wired in `main.dart`) so the app opens locked.
- Tests: `test/pin_test.dart` (not run).

## Feature 23: the real pet-only room (second PIN)

"Hide the health screens" (Home and the Help card) and a second PIN now open a real pet-only room: a full-screen cover with only Gaâmtachi (Feed, Play, Dress up). It shows nothing about doses, schedule, clinics, history or help, and it **writes nothing** (no events, no coins), so a person looking over the shoulder learns nothing.

- **Second PIN:** Settings → Privacy and reminders → PIN lock → "Pet-only PIN". It needs the main PIN, and must be a different one. At the lock screen it opens the pet room with no message that gives it away. The main PIN opens the app as before. Turning off the main PIN turns this one off too. Same wrong-try waits as the main PIN (a wait blocks both).
- **Leaving the room:** "Unlock" asks for the main PIN when there is one. Without a PIN the room closes at once. Coming back after being away more than 30 seconds asks for a PIN again.
- **Not hidden:** the app still shows "PIN lock" in Settings once someone is inside the real app. Someone who knows the app well may know a pet-only PIN exists. It is not a promise of safety against that person.
- **Removed:** the old "Camouflage" prototype screen. A hidden health screen is now a cover over the whole app, so nothing underneath can be reached.
- Tests: `test/pet_only_test.dart` (not run).

## Static check (no compiler)

Nothing in this project has ever been compiled. These checks were run by script instead and found nothing to fix:

- `python3 tool/check_imports.py .`: every file imports the classes and functions it uses.
- Brackets balance in every Dart file; no `await` outside an `async` function; every method the screens and tests call on the store exists.
- `python3 tool/check_l10n.py`: every English string has a Vietnamese line, placeholders match.

One real fix came out of the read-through: the lock screen built its `OverlayEntry` on every rebuild. It is now created once.

**First thing to do on a machine with Flutter:** run `flutter pub get`, then `flutter analyze`, then `flutter test`. Expect some compile errors: 23 features were written without a compiler. Send me the output and I will fix them in one pass. The `speech_to_text` calls (Feature 17) are the most likely to need a rename.

## Feature 24: placeholder screens made real

Several Settings screens were prototype text. They now show real data, or say honestly what the app does not keep.

- **Consent history:** the real answers and dates from the log (Backup, AI Advisor, Sharing with human review), a log of changes, and "Withdraw AI Advisor consent". Only scope, answer and date are kept.
- **Our journey:** the milestone list comes from the game settings and the log (Done, Open it, or "In N days"). Tapping "Open it" opens the gift.
- **How firm should Gaâmtachi be?** (Settings): Gentle, Standard or Strict. It only changes how many extra follow-up nudges come after a late dose (0, 2 or 3 days). The reminder at dose time is always sent, and no clinical rule uses it.
- **Backup row:** shows Off, On, or "On · last backed up ..." (the time is only remembered until the app closes).
- **Log out:** erases this phone and goes to the first screen. It says whether a backup exists to bring the data back.
- **What Gaâmtachi remembers / What the Advisor remembers / My devices:** the invented sample entries are gone. The text now says what is true: Gaâmtachi keeps no notes, the Advisor keeps nothing between questions (and shows the questions left this month), and a new phone restores from the backup with the password.
- **Removed:** the "Change password" screen, because it did nothing. It still needs building (it must re-encrypt the backup and the local key).
- **Still placeholders:** "That helped" and "Flag for human review" in the Advisor chat (the second needs a server), the recent-coins list on Rewards, the mini-game, and the source line on the learning card.
- Tests: `test/settings_screens_test.dart` (not run).

## Feature 25: change password

> **Removed in Feature 40** (there is no password).

Settings → Account and backup → **Change password**. The password only protects the backup (the phone's own database uses a separate key in the keystore), so changing it means making a new backup:

1. The current password is checked against the key this phone holds.
2. The phone syncs first, so nothing is lost.
3. A new salt and key are made, the whole history is sealed again, and the server swaps the old copy for the new one **in one step** (`replaceAll`). If the server sees that another phone uploaded in between, it refuses and nothing changes. If the phone is offline, nothing changes.
4. Only after the server accepts does this phone keep the new key.

- **Other phones:** they still hold the old key. Their next sync fails and the app tells them: log out and restore with the new password (Settings → Log out). Nothing is lost, because the backup holds everything.
- **Server work:** the backend needs one new call, `POST /v1/backup/replace` (see `http_backup_client.dart`): body `{salt, expectedHead, chunks[]}`, atomic, `409` when `expectedHead` is not the current head. For a big history this is one large request. Chunk it, or stream it, if it grows.
- **Small gap:** if the app is killed after the server accepts and before the phone saves the new key (a fraction of a second), this phone would hold the old key. Fix: log out and restore with the new password.
- The password is never written to the log or to disk, and the screen clears the fields when it closes.
- Tests: `test/password_change_test.dart` (not run).

## Feature 26: real "Recent" coins on Rewards

The three made-up rows are gone. The Rewards screen now lists the last five times coins were earned, newest first, with the date and the amount that was really added. It is built from the log (`Projection.coinLog`), so it is the same after a restart. Only earnings are listed: a card read twice in a day, or anything that paid nothing, is not shown. Spending is not shown.

Also fixed: the label on the "Coins found" screen ("Right on time", "A bit late", "Late, and still counted") was never translated. It is now.

Tests: `test/recent_coins_test.dart` (not run).

## Feature 27: "That helped" on Advisor answers

After a real Advisor answer two buttons appear: **That helped** and **Not helpful**. One tap, then "Thanks for telling me". They do not appear after an error, a help card, or a "please agree first" message, and not twice for the same answer. Asking again clears them.

- **Kept:** one `adviceRated` event with only `{helped: true/false}`. No question, no answer, no text. It is tagged as journal, not clinical, and changes no coins, streak or clinical state.
- **Shown:** "What the Advisor remembers" now says how many answers were found helpful ("2 of 3").
- **Removed:** the "Flag for human review" row. It needs a server and a consent flow that do not exist yet, and a button that does nothing is worse than none.
- The ratings are not sent anywhere. If the team wants quality numbers, they need a separate, explicit opt-in.
- Tests: `test/advisor_feedback_test.dart` (not run).

## Feature 28: the mini-game "Catch the stars"

The placeholder card is now a small game: drag (or tap) to move Gaâmtachi left and right and catch falling stars. No timer, no lives, no score to beat: a missed star just goes away. **Nothing is saved, no events are logged, no coins are paid.** It pauses by itself when the app goes to the background, and has a Pause button. With "reduce motion" on, the stars fall at half speed.

- `lib/ui/star_game.dart`: `StarField` holds the rules (no drawing, easy to test); `WStarGame` draws it.
- Design to check on a real phone: speed, star size, and how big the catching band is. They are first guesses (`StarField` and `_WStarGameState`).
- Tests: `test/star_game_test.dart` (not run).

## Feature 29: learning cards

The single made-up card is now a small set in `lib/content/learning_cards.dart` (7 cards: late dose, first days, testing, supply, other medicines, being kind to yourself, travel). Today's card changes each day, and "Another card" steps to the next one. Reading a card pays coins once a day, as before, and the button says so ("Got it · +2 coins", then just "Got it"). Only the card's id is logged, never anything typed.

- **All wording is a draft for clinical review.** Every card has `reviewed: false` and `source: null`. The rule is the same as for the Help card:
  - In the prototype the cards show with a "Wording for clinician review" note.
  - **In a release build a card is shown only after a clinician has reviewed it and filled in its source.** Until then the screen says "No cards right now". Nothing unreviewed can reach a real person.
- A test keeps the cards free of numbers (no hours, doses or days given as medical advice) and short, and refuses a reviewed card with no source.
- The old text "Cards are reviewed by a clinician" was not true yet, so it is gone.
- Tests: `test/learning_cards_test.dart` (not run).

## Feature 30: launcher icon

Gaâmtachi's happy face on the app's mint colour. It is drawn from the same shapes as the in-app pet (`tool/make_icons.py`, needs Pillow), so it matches, and it is a pet and nothing else: the icon does not say what the app is for.

- `assets/icon/icon.png`: 1024 px, solid, no transparency (iOS and old Android).
- `icon_foreground.png` + mint background `#DDEFE9`: Android adaptive icon, with Gaâmtachi kept inside the middle 60% so round and squircle crops do not cut him.
- `icon_monochrome.png`: Android 13+ themed icon (white shape with the face cut out; the system tints it).
- **To apply:** `flutter pub get`, then `dart run flutter_launcher_icons` (settings are in `pubspec.yaml`). Re-run `python3 tool/make_icons.py` first if you change the drawing.
- The small notification icon is separate (`platform/android/ic_stat_notify.xml`, already wired).
- Not done: store artwork (Play feature graphic, App Store screenshots) and a splash screen.
- Note: the icon is original artwork of the pet in this project. Check it against the team's brand before launch.

## Feature 31: background backup

Backup now also runs on its own, roughly once a day, without the app being open.

- `lib/services/background_backup.dart`: the `BackgroundBackup` interface, a Workmanager version, a no-op and a recording one for tests. The job needs a network and a battery that is not low, first runs about 6 hours after being set up, and retries with a 15-minute exponential backoff.
- The store schedules the job when backup is wanted (consent given, backup not switched off) and cancels it when that stops being true (settings, withdrawn consent, log out, delete account). It only talks to the system when the answer changes.
- The job re-reads the log itself (`backupAllowed`) and does nothing if consent was withdrawn, so a stale schedule cannot upload against the person's wishes. It never throws.
- `lib/app/backup_wiring.dart` builds the service the same way for `main()` and for the job, so both use the same database and keys.
- `eraseThisPhone` now also forgets the backup key on this phone.
- Android: roughly daily, the system decides the exact time. iOS: opportunistic only (no promised schedule); `platform/apply.py` adds `UIBackgroundModes` (fetch, processing) and the `gaamtachi.backup` task identifier. Also register the task in `AppDelegate.swift` as the workmanager docs describe (`WorkmanagerPlugin.registerPeriodicTask(withIdentifier:frequency:)`), which the script cannot do safely.
- Needs checking on a real build: the `workmanager` calls were written from its docs and never compiled; the job opens the SQLCipher database from a second isolate, so test that it never clashes with the app being open at the same time (if it does, skip the run when the app holds the database).
- The job signs in from the login the phone kept (see Feature 33).
- Tests: `test/background_backup_test.dart`.

## Feature 32: the second safety net (optional model loader, reviewed assets pending)

The rules stay in charge. Behind them sits an optional meaning-based check that catches
phrasings the rules do not know. It can only **add** a help hit, never remove one, and when
no model is shipped it is simply off.

- `lib/services/embedding_model.dart`: `EmbeddingModel` (text to vector), `NoEmbeddingModel`, a test-only bag-of-words one, `cosine`.
- `lib/services/semantic_safety_net.dart`: `ReferenceVectors` (example sentences per category, already turned into vectors, with model id, size and a threshold per category; rejected if malformed) and `CosineSafetyNet`. A model/vector mismatch, a crash or a 2-second timeout all mean "no opinion".
- Advisor: when a compatible semantic model is loaded, the second net runs before anything is sent; a hit opens the help card and the question never leaves the phone. Without its manifest entry and reference vectors, deterministic rules remain the active path.
- Gaâmtachi chat: when the optional net is loaded, it can add a careful "tap Help…" line and aim the Help card at the topic. It never removes a rule-based hit.
- A names-and-places `EntityFinder`/GLiNER pass is not implemented; Advisor redaction remains rule-based.
- `tool/build_safety_vectors.py`: builds the vectors file from reviewed example sentences. Not run here.
- Tests: `test/second_net_test.dart` (fakes only).

**Current status and remaining work:**
- The loader supports a cosine safety net using EmbeddingGemma 2 and precomputed reference vectors. The committed `assets/models/manifest.json` has no `safety_net` entry, so this detector is not enabled by the bundled model set; deterministic rules remain active.
- `EntityFinder`/GLiNER is not implemented in the current app. Redaction remains rule-based.
- Review example sentences in English and Vietnamese and measure thresholds on held-out data before enabling semantic detection.
- `tool/export_models.py` currently defaults to a Laya manifest, but `model_loader.dart` only registers the `cosine` safety-net builder. Use `--safety cosine --examples <reviewed-examples.json> --no-laya-download` for the supported path, or implement a Laya builder before loading that export.

## Known limits, addressed

- **Password change cut short (fixed).** The new key and salt are now written to the keystore as a *pending change* BEFORE the server is asked to swap. If the phone dies or loses the connection afterwards, the next sync (or the next password change) asks the server which salt it holds: the new one means the swap happened and the phone adopts the new key; the old one means it did not and the note is dropped. Offline leaves it pending for next time. `BackupService.recoverPending`, `PendingChange`; tests in `test/password_change_test.dart` ("a password change cut short"). One edge remains: if the server copy was deleted in the meantime, recovery would write the new salt to an empty server, which is harmless (the next sync uploads everything again).
- **Pet-only room (unchanged, on purpose).** It shows only Gaâmtachi and writes nothing, so Gaâmtachi does not remember being fed. That is the point: a second set of saved data would be a second place where health or app data could leak, and would make "which PIN did I open with" visible in the log. The README note stays: it is a cover against a glance, not a promise of safety against someone who knows the app.
- **Store artwork and splash (added).** `python3 tool/make_icons.py` now also writes `assets/icon/splash.png`, `assets/store/play_icon_512.png` and `assets/store/play_feature_1024x500.png` (Gaâmtachi, the name and a neutral line; change the line to your final wording). `flutter_native_splash` is configured in `pubspec.yaml`: run `dart run flutter_native_splash:create` once. Still to make by you: store screenshots (take them from a real build with demo data; use the demo `main_demo.dart`), the store text, and the Apple 1024 icon is `assets/icon/icon.png`.

## Feature 33: the backup login comes from the password

No token and no account: the password is enough to find and open the backup on any phone.

- `BackupCrypto.deriveLogin(password)`: a second Argon2id run over the same password with a fixed, different salt. The encryption key still uses a random salt, so the login cannot give the key and the key cannot give the login. The server sees only the login (sent as `Authorization: Bearer <login>`), never the password or the key.
- The phone keeps the login in the keystore beside the key. `BackupService` tells the client who is calling before each operation, so the background job (a fresh client in a new isolate) works too.
- **Enable:** if a backup already exists under this password's login the answer is "already exists": restore it if it is yours, otherwise choose a different password. **Restore:** a wrong password and a missing backup look the same ("No backup found for this password") and asking creates nothing on the server.
- **Change password:** the account moves to the new login in the same atomic swap (`POST /v1/backup/replace` now carries `newLogin`; 423 when another account already uses it, shown as "You cannot use that password"). Another phone that still has the old password gets 404 on its next sync and is told to log out and restore with the new password. Cut-short changes are settled by reading the salt under the NEW login (a read, never a create), which also removes the old edge case.
- **Server contract** (`lib/data/backup/backup_client.dart`, `http_backup_client.dart`): an account is created only by the salt write; chunks for an unknown login get 404; store a hash of the login (hash it again with a server-side secret); no email, phone number or other identity.

**Honest limits:**
- Anyone who guesses a password reaches that backup. The server cannot tell a guesser from the owner, so it MUST rate-limit by IP and time and answer the same way for a wrong login and a missing one. The strength of the password is the strength of the backup. Consider a longer minimum (now 10) and a blocklist of common passwords.
- Two people with the same password would end up with the same login: the second is told "already exists" and must choose another. That message does tell them someone uses that password, a small leak that rate limiting must cover.
- A phone that enabled backup before this feature has no stored login and must log out and enable again (nothing shipped yet, so this only matters for test builds).
- Tests: `test/password_change_test.dart` ("login from the password"), `test/backup_test.dart`. Never run.

## Feature 34: one phone per account

An account is active on one phone at a time. Signing in on a new phone restores everything from the backup and signs the previous phone out.

- **Device id:** each phone makes a random id (kept in the keystore, never in the event log, gone when the phone signs out) and sends it as `X-Device`.
- **Sign in (Restore screen):** the phone reads and opens the backup first, then `claim`s the account. A wrong password, a missing backup, or no connection never displaces anyone.
- **Signed out:** the old phone finds out the next time it talks to the server (when the app opens, at start, on its timed sync, or from the background job). Uploads, replace and delete from it are refused (403, `BackupDisplaced`). The app then wipes this phone like "log out", goes to the first screen and explains once: "You signed in on another phone…". The background job cannot wipe the database itself, so it leaves a note (`readDisplaced`) that the app acts on at the next start.
- **Backup is automatic** once the person has agreed to it (consent still comes first): about 1 to 20 minutes after a change while the app is open, and about daily in the background.
- **Server contract:** the phone that creates the account is the active one; `GET /v1/backup/active`, `POST /v1/backup/claim`; 403 on writes from any other device; reads of the salt and chunks stay open to anyone with the login.
- **Limits:** anything logged on the old phone since its last upload is lost when it is signed out (the new phone started from the server copy). A phone that is switched off or offline keeps its local data until it next reaches the server; until then both phones may be used. The server cannot tell a stolen-password login from the owner, so the password rate limits from Feature 33 matter even more now: a successful guess takes the account over.
- **Tests:** `test/single_device_test.dart`. The earlier chain and conflict tests keep two writers by switching `singleDevice` off in the in-memory server.

## Feature 35: a last upload before signing out

Nothing logged on a phone is lost just because it signed out.

- **Log out (by choice):** the store first uploads whatever the backup has not seen (`BackupService.finalUpload`), then erases the phone. If the upload cannot be made (offline, or it takes longer than `lastUploadTimeout`, 8 seconds), nothing is erased: the screen says so and offers "Try again" or "Log out anyway" (`logOut(force: true)`), so data is only given up when the person says so. With backup off (no consent, or switched off) nothing is uploaded, as before.
- **Forced sign-out (another phone took the account over):** the displaced phone also makes its last upload before it wipes itself. The server allows this one thing for a phone that WAS active: appending chunks with `X-Final-Upload: 1` (never replace, never delete; a phone that was never active is refused). The phone that took over merges the late chunks on its next sync (conflict, pull, push). If the last upload fails, the phone is wiped anyway.
- **"I forgot my PIN"** does the same last upload first, but never blocks.
- **Where it runs:** `AppStore._lastUpload` (waits for a running sync, times out), `logOut`, `eraseThisPhoneAfterUpload`, `signOutBecauseDisplaced`. The background job still cannot wipe; it leaves the note, and the upload happens at the next app start.
- **Limits:** a phone that is offline when displaced keeps its events only until the wipe at its next contact with the server; if it is offline at that point too, those events are lost. A displaced phone's events arrive on the new phone after its first sync, not at once.
- **Also fixed:** `lib/l10n/vi.dart` was stale (it was not regenerated after the Feature 32 to 34 strings). It is regenerated now. Always run `python3 tool/check_l10n.py --write` after adding strings.
- **Tests:** `test/single_device_test.dart` ("last upload before signing out", store tests).

## Feature 36: the models plugged in (VisionPsy2 and EmbeddingGemma 2)

The local text-generation and embedding paths have model code, with loading gated by the verified manifest and device hardware support. The optional safety-net loader is independent of local Chat, but the committed manifest does not enable it; the names-and-places finder is not implemented. Local on-device chat models (embedding, LLM and RAG) load only after setup is selected and required files are provisioned and verified.

**Local chat availability:** there is no build-time alpha switch. Eligible devices can set up local Chat on demand; unsupported devices do not load or provision the local chat models. The FAQ content and remote AI Advisor remain separate experiences. See [`../docs/local_ai_alpha.md`](../docs/local_ai_alpha.md) for setup and hardware eligibility details.

**Code (`lib/models/`)**
- `llama_embedding_model.dart`: provides 768-dimensional dense embeddings with `google/embeddinggemma-2` in GGUF via `llamadart`, using EmbeddingGemma's search-query prompt and native mean-pooling/L2 normalization.
- `model_runner.dart` (`ModelRunner`, `ModelTensor`): shared tensor and model runner interfaces for on-device inference without ONNX runtime dependencies.
- `device_profile.dart` and `llm_engine_factory.dart`: device hardware profiling (RAM, SoC, Neural Engine/NPU) and execution routing (native Core ML / MLX Swift / LiteRT-LM with automatic fallback to `llama.cpp` GGUF).
- `llama_cpp_engine.dart`: unified `LocalLlmEngine` implementation running the VisionPsy2 GGUF via `llamadart`.
- `model_loader.dart`: reads `<app support>/models/`, validates the manifest and each listed file by SHA-256, builds supported entries, and leaves missing or invalid components off. `AppStore` invokes loading from eligible Chat setup after assets are installed; device hardware support gates local embedding, LLM and RAG loading.
- `tool/export_models.py`: prepares the manifest and reference vectors with `google/embeddinggemma-2`.
- Tests: `test/device_profile_test.dart`, `test/llama_embedding_model_test.dart`, and `test/model_integration_test.dart` cover device profiling, streaming/batch generation, embedding normalization, and manifest loading with fakes.

**App UI device E2E suite:** `integration_test/app_e2e_test.dart` exercises onboarding and a daily dose, injection setup, 2-1-1 setup and mission launch, companion/chat/shop/rewards navigation, and settings. It also smoke-renders every registered screen route:

```sh
flutter test integration_test/app_e2e_test.dart -d <device-id>
```

The suite uses a fixed clock, in-memory store, and no-op platform services; it does not exercise real Google/Apple sign-in, cloud backup, microphone, or OS notification dialogs.

**VisionPsy2-850M mobile model:** The app uses the Qwen3.5-based fine-tune `VisionPsy2-850M-q4_k_m-imat.gguf` (about 464 MB) for its local text-generation path. Its manifest pins SHA-256 `9f808ec89a2470e3af3d5ac77ad8ae4e580aceeab1a0842f4f71e8494ec3a401`. The current Flutter chat interface sends text only; image understanding additionally requires `mmproj-VisionPsy2-850M-q8.gguf` and multimodal inference wiring, which are not included.

```sh
mkdir -p build/models
MODEL=build/models/VisionPsy2-850M-q4_k_m-imat.gguf
curl -L --fail \
  'https://huggingface.co/qvac/VisionPsy2-850M-GGUF/resolve/main/VisionPsy2-850M-q4_k_m-imat.gguf' \
  --output "$MODEL"
echo '9f808ec89a2470e3af3d5ac77ad8ae4e580aceeab1a0842f4f71e8494ec3a401  build/models/VisionPsy2-850M-q4_k_m-imat.gguf' \
  | shasum -a 256 -c

# Install the debug app first, then provision the model into its app-support directory.
adb -s <device-id> push "$MODEL" /data/local/tmp/visionpsy2.gguf
adb -s <device-id> shell run-as com.gaamtachi.gaamtachi mkdir -p files/models
adb -s <device-id> shell run-as com.gaamtachi.gaamtachi \
  cp /data/local/tmp/visionpsy2.gguf files/models/VisionPsy2-850M-q4_k_m-imat.gguf
```

**Still needed before release**
1. If enabling the semantic safety net, generate EmbeddingGemma 2 reference vectors from reviewed examples and validate thresholds on held-out English and Vietnamese data; the current bundled manifest does not enable this detector.
2. Keep the model manifest and its pinned hash in sync when model artifacts change, and configure reachable download URLs for the intended build.
3. Test model downloads, setup, memory use and inference on real Android and iOS devices. Unit and integration tests use fakes and do not establish device performance or provider sign-in behavior.

## Feature 37: example sentences for the second safety net (drafts for review)

`examples/` holds the sentences the meaning check learns from: `safety_examples.json` (about 230 positives, English and Vietnamese, five categories), `safety_negatives.json` (70 sentences that must not open the help card, including figures of speech like "buồn cười chết mất" and ordinary PrEP questions) and `safety_borderline.json` (30 ambiguous lines for the clinical team to decide). `examples/README.md` explains the review steps.

- `tool/tune_thresholds.py` suggests a threshold per category (just above the highest negative score), reports leave-one-out recall and the closest negatives, shows what each borderline sentence would do, and writes the thresholds into `reference_vectors.json`. Not run here.
- `test/safety_examples_test.dart` checks the files: known categories, at least 40 per category, both languages, no repeats, and that the keyword rules already treat every negative as calm.
- `low_mood` is left out on purpose (it only adds a kind line, it never opens the help card).
- **These are drafts.** They need review by a clinician or peer worker and a native Vietnamese speaker, plus the real ways your clients write and the near-misses they send, before they are used. No real person's message is in them.

## Feature 38: cloud backup with a user-held key and required sign-in (replaces Features 3, 25, 33, 34, 35's password and server parts)

**Compiled and unit-tested; not yet tested on a device.** Written from the backend spec v3.3 (`api/BACKEND_SPEC.md`, section 13) and package documentation.

**What changed for the person**
- New users must sign in before onboarding. Google sign-in is supported on web when `GOOGLE_CLIENT_ID` is supplied; web sign-in authenticates access only and does not provide cloud backup. Apple sign-in is hidden by default and can be enabled for testing with `--dart-define=APPLE_SIGN_IN_ENABLED=true`. Sign-in is not consent to the Advisor; that stays a separate step.
- Cloud backup is off by default. Supported native builds can opt in with `--dart-define=BACKUP_ENABLED=true`; web sign-in never enables cloud backup. With the flag enabled, Google Drive and iCloud can find an existing backup or create one, and restore requires the person's backup key.
- In opted-in builds, backup can also be turned on or off later in Settings > Backup. Android: **Google Drive**. iPhone: **Google Drive** or **iCloud (Apple)**, side by side.
- The backup is locked with a random 32-byte key made on the phone. The key is shown once in **Your backup key** (14 groups of 4, checksummed; Copy clears the clipboard after about a minute; the window is kept out of screenshots while it is open). Log out warns if the key was never saved.
- Restore: paste the key, choose where the backup is, sign in. A wrong key changes nothing. Android may fill the key by itself from Block Store.
- One active phone is **cooperative**: a marker file names the phone that last took over. A displaced phone shows a notice and stops backing up; **Use this phone** takes it back. Nothing is erased or signed out. A last upload before log out still merges (events have unique ids).
- Advisor: **Agree and sign in with Google** (or Apple on iPhones). One exchange gives a session token; the ID token is never stored. Withdrawing is told to the server; **Delete my Advisor data** erases the server's record and resets the monthly count.

**Where it is** (all under `lib/`)
- `data/backup/backup_provider.dart` (folder-of-files interface, in-memory fake), `drive_backup_provider.dart` (Drive v3 REST, `appDataFolder`; duplicate names are settled by creation time), `cloudkit_backup_provider.dart` (channel `gaamtachi/cloudkit`).
- `backup_crypto.dart` (random key, AES-GCM, chain hash only as associated data, marker), `backup_key.dart` (key <-> text), `backup_state.dart` (key store with Block Store mirror, chain state), `backup_service.dart` (enable, restore, sync, use this phone, final upload, delete).
- `services/auth/` (`identity.dart`, `google_identity.dart`, `apple_identity.dart`, `advisor_session.dart`), `app/backup_wiring.dart` (wiring, client ids, hosts).
- `ui/backup_widgets.dart` (first-screen sign-in, Backup, key, restore, Advisor agree and delete). Screens come from `tool/gen_screens.py`; Vietnamese from `tool/l10n/vi_21.py`.
- Native: `platform/android/BlockStoreChannel.kt.tmpl`, `platform/ios/CloudKitChannel.swift`; `platform/apply.py` copies them and lists the Xcode steps (iCloud/CloudKit container, Sign in with Apple, registering the channel).

**Removed:** password, salt, Argon2id, backup login, server chain hash, server-side one-active-phone checks, change-password screen, the "signed out by another phone" dialog, `HttpBackupClient`, and their tests.

**Before release**
- **Configure Google OAuth before testing Google Sign-In.** Use the IDs from the app's Google Cloud project; they are public client identifiers, not client secrets.
  1. Create a **Web application** OAuth client and pass its public client ID to Flutter with `--dart-define=GOOGLE_CLIENT_ID=<public-client-id>`. Flutter uses this ID for native `serverClientId` and browser sign-in. The backend must separately accept it in its server-side `GOOGLE_CLIENT_IDS` configuration.
  2. Create an **iOS** OAuth client for bundle ID `com.gaamtachi.gaamtachi`. Add its client ID as `GIDClientID` in `ios/Runner/Info.plist`, and register the reversed client ID as a URL scheme in `CFBundleURLTypes` so Google can return to the app.
  3. Create an **Android** OAuth client for application ID `com.gaamtachi.gaamtachi` and the SHA-1 fingerprints of the signing certificates used for debug and release builds.
  4. Configure the backend `GOOGLE_CLIENT_IDS` to accept the Google client IDs used for sign-in, and configure its Apple audience separately if Apple Sign-In is enabled. Never put an OAuth client secret in the app.
- If `GOOGLE_CLIENT_ID` is omitted, Flutter does not offer Google sign-in. Configure the native iOS client ID and callback URL scheme as described above; web deployments must also register their origin as an authorized JavaScript origin.
- Cloud backup is independently default-off. Add `--dart-define=BACKUP_ENABLED=true` to native Android/iOS builds to expose supported Drive/iCloud backup. Leaving it unset disables backup UI and cloud jobs without deleting local history or existing cloud backups; web has no cloud-backup provider even when this flag is set.
- Set `ADVISOR_BASE_URL` at build time for each deployment; it defaults to an invalid placeholder so a real API host is not silently assumed.
- Check the calls in `google_identity.dart` (google_sign_in 7.x), `apple_identity.dart` (sign_in_with_apple), `drive_backup_provider.dart` against a real account, and the Swift and Kotlin files on real phones. In particular: silent Drive tokens in the background job, CloudKit listing (needs the `BackupFile` record type queryable by `recordName`), Block Store restore.
- Apple review: sign-in is required before onboarding, while Apple sign-in is hidden by default pending testing (`APPLE_SIGN_IN_ENABLED=true` opts in). Whether Apple treats Google as a "primary account" login is still Apple's call (backend spec OPEN-10).
- Legal advice for Vietnam (backend spec OPEN-12): a cloud provider learns that the person uses the app, and Advisor questions go to a server and a model provider abroad.
- Tests added: `backup_key_test`, `backup_service_test`, `drive_provider_test`, `advisor_session_test`, `store_cloud_test`, `backup_screens_test`; `background_backup_test`, `advisor_test`, `setup_test` updated.


## Advisor loading state

While an Advisor request is active, the waiting bubble shows a generic localized label whose
punctuation cycles locally. The backend does not generate progress text or send stage/step events;
the gateway streams the answer or error and retains request cancellation. This keeps retrieval and
model-stage details out of the temporary bubble and avoids a progress-only model call. The client
validates the response structure but does not screen generated content for safety or medical
accuracy; upstream safety checks must be evaluated separately.


## Web (Flutter web, mobile first)

Code: `web/`, `lib/app/bootstrap*.dart`, `lib/data/web_event_repository.dart`, `lib/ui/web_frame.dart`, `test/web_support_test.dart`.

```
flutter config --enable-web
flutter run -d chrome --dart-define=GOOGLE_CLIENT_ID=<public-client-id>  # use a web OAuth client; see below
flutter build web --release \
  --dart-define=GOOGLE_CLIENT_ID=<public-client-id> \
  --dart-define=ADVISOR_BASE_URL=https://<pages-project>.pages.dev  # output in build/web
```

**Mobile first.** The page is a phone app in a browser: `viewport-fit=cover`, no pull-to-refresh or rubber-banding, a manifest so it can be added to the home screen and opens full screen (portrait). On a wide window the app stays one phone-width column (480 px) in the middle (`WWebFrame`); on a phone-sized window it fills the screen. Design and test at 360 to 430 px wide first.

**One entry point, two builds.** `lib/app/bootstrap.dart` exports `bootstrap_io.dart` (Android and iOS) or `bootstrap_web.dart` (browser), chosen by the compiler (`dart.library.js_interop`). Phone-only code (SQLCipher, WorkManager, local notifications, GGUF/TFLite inference, `dart:io` file caches) stays behind the phone bootstrap or conditional model-loading facades, so the web build never compiles the native model stack. Everything else (store, screens, rules, companion) is shared.

**What the browser build does differently.**
- **Storage is weaker.** Events are sealed with AES-256-GCM (event id bound in) and kept in the browser's storage, but the key is in the same browser profile. Anyone who can use that profile can read the data. Fine for trying the app; the phone app's keystore-backed log is the safer home for a real record. Clearing site data erases everything, and there is no backup on the web yet.
- **No reminders.** A web page cannot wake itself at dose time when it is closed. Say so in the UI before relying on it.
- **No cloud backup.** Google sign-in authenticates access only and is available when the build supplies `GOOGLE_CLIENT_ID`; configure the deployed web origin as an authorized JavaScript origin and allow that client ID in the backend's `GOOGLE_CLIENT_IDS` environment setting.
- **No on-device safety models** (the written safety rules still run), no microphone, no background jobs, no screen-capture blocking. "Hide the app when I leave it" still covers the screen when the tab loses focus.
- **Fonts** load from Google Fonts at run time, which tells Google that this browser opened the app. For a privacy-first launch, bundle Nunito (see Run above) before shipping the web build.
- **Server**: serve over HTTPS and add a Content-Security-Policy that matches your host. When the Advisor API is reached through the same-origin Pages Function below, the browser does not need CORS enabled on Cloud Run for those API calls.

### Deploy the web UI on Cloudflare Pages and proxy the API to Cloud Run

The Flutter web app is static files in `build/web`. The Pages Function is server-side code deployed alongside those files; it is not included in the Flutter bundle and does not move the Go backend off Cloud Run.

```text
Browser or Flutter client
  -> https://<pages-project>.pages.dev/v1/...
  -> Cloudflare Pages Function (functions/v1/[[path]].ts)
  -> private Go API on Cloud Run
```

The function adds a Google Cloud Run ID token in `X-Serverless-Authorization` and forwards the user's app session in `Authorization`. It passes the response stream through for `POST /v1/advisor/ask/stream`.

#### Cloudflare Pages settings

Use a **Direct Upload** Pages project and Wrangler for deployments. This lets you build Flutter in an environment with the Flutter SDK and deploy the Pages Function with it. Run Wrangler from the `flutter/` directory so it sees `functions/`:

```bash
cd flutter
npx wrangler login
npx wrangler pages project create <pages-project> --production-branch main
```

The project will be available at `https://<pages-project>.pages.dev`. Direct Upload projects cannot later be switched to Git integration; use Wrangler in GitHub Actions if you want automatic deployments. [Cloudflare Direct Upload guide](https://developers.cloudflare.com/pages/get-started/direct-upload/).

In **Settings > Variables and Secrets**, add the Pages Function's two runtime bindings. These are separate from Flutter's build-time `--dart-define` values below:

- `CLOUD_RUN_ORIGIN` as a variable, set to the Cloud Run service URL, such as `https://advisor-<hash>-<region>.run.app` (no path).
- `GCP_SERVICE_ACCOUNT_KEY` as a **secret**, containing the complete JSON key for the dedicated proxy service account. Never put this JSON in the repository or in Flutter's `--dart-define` values.

Add the values to the production environment; add them to preview deployments only if previews should be able to call the backend. The function file must remain at `flutter/functions/v1/[[path]].ts` relative to the Pages root so `/v1/*` API paths reach it.

Build the UI with the Pages origin and your public Google web client ID, then deploy from the `flutter/` directory:

```bash
flutter build web --release \
  --dart-define=GOOGLE_CLIENT_ID=<public-client-id> \
  --dart-define=ADVISOR_BASE_URL=https://<pages-project>.pages.dev
npx wrangler pages deploy build/web --project-name <pages-project>
```

Wrangler uploads both `build/web` and the sibling `functions/` directory. Dashboard drag-and-drop uploads do not compile or deploy Pages Functions, so use Wrangler for every deployment of this project. [Cloudflare Pages Functions setup](https://developers.cloudflare.com/pages/functions/get-started/). `ADVISOR_BASE_URL` is also the API origin for mobile builds that should use the Pages proxy.

The Flutter build-time values are `GOOGLE_CLIENT_ID` (public Google OAuth web client ID) and `ADVISOR_BASE_URL` (the Pages origin). They are compiled into the app; the Pages Function cannot read them as runtime environment variables.

#### Google Cloud IAM setup

Create a dedicated service account for the Pages Function. Enable the Service Account Credentials API and grant only the permissions needed to call Cloud Run and mint an ID token for this service account:

```bash
gcloud services enable iamcredentials.googleapis.com --project=<project-id>

gcloud run services add-iam-policy-binding <cloud-run-service> \
  --region=<region> \
  --project=<project-id> \
  --member="serviceAccount:<proxy-sa>@<project-id>.iam.gserviceaccount.com" \
  --role="roles/run.invoker"

gcloud iam service-accounts add-iam-policy-binding \
  <proxy-sa>@<project-id>.iam.gserviceaccount.com \
  --project=<project-id> \
  --member="serviceAccount:<proxy-sa>@<project-id>.iam.gserviceaccount.com" \
  --role="roles/iam.serviceAccountOpenIdTokenCreator"
```

The token-creator grant is on the proxy service account resource itself: the member and the resource are both `<proxy-sa>@<project-id>.iam.gserviceaccount.com`. In the Console, open **IAM & Admin → Service Accounts**, select the proxy service account, open its **Permissions** tab, and under **Principals with access** choose **Grant access**. Enter the same proxy service account email as the principal, select **Service Account OpenID Connect Identity Token Creator** (`roles/iam.serviceAccountOpenIdTokenCreator`), then save. This is separate from **Cloud Run Invoker**, which is granted on the Cloud Run service (shown in the command above).

Create a JSON key for this dedicated proxy account in **IAM & Admin → Service Accounts → <proxy service account> → Keys → Add key → Create new key → JSON**. Store the complete downloaded JSON contents only as the Pages secret `GCP_SERVICE_ACCOUNT_KEY`; never commit the file or put it in Flutter's `--dart-define` values. This is a long-lived credential. Keep this account limited to the two permissions above, remove the downloaded local key file after securely storing it in Cloudflare, and rotate/delete the key if exposed. If your organization blocks user-managed service-account keys, this Pages Function's current authentication implementation cannot use that policy as-is; an approved keyless authentication design would be needed.

Cloud Run's request audience must be the `run.app` service URL in `CLOUD_RUN_ORIGIN`, even if users access the API through a Pages URL. See [Cloud Run service-to-service authentication](https://cloud.google.com/run/docs/authenticating/service-to-service) and [Google ID token permissions](https://cloud.google.com/iam/docs/create-short-lived-credentials-direct).

#### Abuse and cost controls

Keep Cloud Run authentication required and do not grant `allUsers` the Cloud Run Invoker role. This blocks direct unauthenticated calls to `run.app`. The Pages Function itself is public, though, so requests that reach `/v1/*` can be forwarded to Cloud Run. Add Cloudflare rate limiting or WAF rules for sign-in and advisor routes, and keep the backend's own sign-in, session, and per-user limits enabled. The proxy alone does not stop requests sent through Pages from consuming Cloud Run resources.

### Running Web Tests

#### 1. Playwright E2E Suite (`e2e/`)
The Playwright suite verifies responsive layout, localStorage encryption, and BDD user journeys:
```bash
# Build web release
flutter build web --release

# Serve on port 8080
python3 -m http.server 8080 -d build/web

# In another terminal: run Playwright
npm install
npm test
npm run test:ui         # interactive UI runner
npm run test:report     # view HTML report
```

#### 2. Flutter Web Unit & Widget Tests
```bash
flutter test test/web_support_test.dart
```

Configured and unconfigured Flutter web release builds were compiled successfully, along with focused identity/session and native model tests. A real Google sign-in still requires a valid OAuth client ID, authorized web origin and matching backend audience configuration.
