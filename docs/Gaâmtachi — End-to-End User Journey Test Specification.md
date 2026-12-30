# Gaâmtachi — End-to-End User Journey Test Specification (BDD)
**Behavior-Driven Verification Suite for Clinical Integrity, Discretion & Adherence**

*November 2026 · QA, Clinical Verification & System Architecture*  
*Target: Flutter journey tests (`flutter/integration_test/app_e2e_test.dart`, `flutter/integration_test/home_widget_e2e_test.dart`)*

*References:*
- `Gaâmtachi — Revised Architecture & Product Specification.md` (Oct 16, 2026)
- `Gaâmtachi — Product Overview for Investors.md` (Oct 18, 2026)

---

## 1. Executive Summary & BDD Framework

### 1.1 The Shift to Behavior-Driven User Journeys
The current integration-test files are `flutter/integration_test/app_e2e_test.dart` and `flutter/integration_test/home_widget_e2e_test.dart`. They provide journey-smoke coverage, but do not yet implement all 12 features or all verification layers described here.

However, in an HIV Pre-Exposure Prophylaxis (PrEP) digital companion where stigma, trauma-informed care, clinical precision, and privacy are existential requirements, tests must validate **complete human journeys**. The scenarios below are a specification, not a claim that all journeys or test harnesses have been implemented.

This specification adopts **Behavior-Driven Development (BDD / Gherkin)** to define user journeys from the perspective of real personas navigating:
- **Longitudinal compliance:** Multi-week schedules, late doses, freezes, and supply exhaustion.
- **Shame-free emotional safety:** Honest skips, overdue dose cheer-ups, and non-punitive absences.
- **Strict clinical boundaries:** Time windows, 2-1-1 MSM missions, and emergency Post-Exposure Prophylaxis (PEP) escalations.
- **Casual disclosure defense:** The pet-only PIN/view and neutral notifications.
- **Account history sync:** Signed-in event history syncs through the backend; the app does not end-to-end encrypt the server copy.

### 1.2 BDD Conventions for Gaâmtachi

Scenarios state the observable behavior and the appropriate evidence layer; they do not all enforce the same two-layer check:
1. **User surface:** UI text, state, and navigation verified by widget or integration tests.
2. **In-memory event ledger:** `AppStore.log` assertions verify the events and projections in that store. The default integration-test store uses an in-memory repository; this does not prove persistence or encryption.
3. **Repository and platform boundaries:** SQLCipher persistence, backend account-history sync, native widgets, notification delivery, app-switcher privacy, external requests, and device performance require the corresponding repository, platform, network, or device test. A UI journey must not claim these guarantees unless it uses and verifies those real boundaries.

Event assertions must use event types defined in `flutter/lib/domain/events.dart`. A displayed milestone or completed mission may be a projection of existing events, not a separate ledger event. Do not introduce expected event names such as `milestoneReached`, `missionCompleted`, `regimenChanged`, or `clinicalAdvisoryTriggered` unless the product adds and documents them.

#### Common Tag Definitions
- `@critical`: Mandatory gate for any build or release candidate.
- `@clinical`: Rules signed off by clinician advisors (timing windows, 2-1-1 protocol, PEP advice).
- `@game`: Engagement mechanics (streaks, coins, pet emotions, freezes).
- `@privacy`: Disclosure protection, the pet-only view, and encryption safeguards.
- `@offline`: Must execute without network or cloud backend access.
- `@platform`: Requires native platform or OS behavior that a Flutter widget test cannot prove.
- `@device`: Requires a supported physical device or a device-specific benchmark.
- `@feature_flagged`: Runs only when the relevant build-time feature flag is enabled.
- `@repository`: Must exercise the repository or persistence boundary, not only `AppStore.log`.
- `@blocked_product_decision`: Not an acceptance test until the named product or clinical decision is resolved.

### 1.3 Reconciliation Notes Before Turning Scenarios into Assertions

| Topic | Current evidence and specification mismatch | BDD treatment until resolved |
| :--- | :--- | :--- |
| Authentication | Google sign-in is required before onboarding; Apple sign-in is optional on iOS. | Use a deterministic test identity provider; do not call a real identity service. |
| Clinical configuration | The scenario names `v2026.1`, while the default `ClinicalConfig` is a placeholder. | Inject a named, deterministic test configuration and assert its declared values only. Do not present placeholder defaults as clinician-approved production values. |
| 2-1-1 reward cap | The specification says 30 coins; `GameConfig` currently uses 60. | Derive the tested cap from the injected `GameConfig`; keep the product value open until the spec and configuration are reconciled. |
| 2-1-1 plan and exposure capture | The plan screen displays `Tonight`, `Tomorrow`, and `Later this week`, but `planMission()` currently records `tonight`; the exposure screen asks whether the pre-dose was taken 2–24 hours before and `logExposure()` records only `preDoseOk`, not the entered exposure time. Less-than-two-hour warnings and extended-exposure behavior are also not implemented. | Assert the visible choices and the existing boolean event payload only. Do not claim selected plan dates or entered exposure times are persisted, or assert exact timing calculations, until the UI and domain support them; keep those rules `@blocked_product_decision`. |
| Skip reason | The skip screen renders reason chips without a form draft, and `Done` calls `skipDose()` without a reason; the event therefore uses the default `unspecified` reason. | Assert the visible choices and current `unspecified` payload. Do not claim a selected reason is recorded until the screen is wired to the store. |
| Cape price | The scenario says 25 coins; the current catalog price is 200. | Read the price from the catalog in the test and assert the resulting balance from that value, rather than duplicating a price literal. |
| Hotline | The scenario hard-codes `1800-0099`; the shipped clinic seed contains a placeholder. | Use an explicit fake clinic-directory and dialer fixture. Do not present a placeholder or unverified number as a real hotline. |
| Regimen switching and pet-care actions | The current edit path edits the active regimen and records `scheduleEdited`; the spec's cross-regimen event is not implemented. Feed/Play/Cuddle were intentionally removed from the standard Pet Room because they were inert. | Keep cross-regimen switching out of acceptance tests until implemented. The Pet Room journey should assert those three actions are absent; pet-only callback-backed actions are a separate flow. |
| Reflective memory and chat history | Mood check-in stores the selected label; sent pet and Advisor messages and replies are persisted as event history and included in account backup. Voice audio is retained temporarily on-device and backed up only when the unchanged transcript is sent; canceling or editing discards the audio. | Specify mood memory separately from saved chat history; do not describe chat as unsaved or imply the app creates a semantic memory from it. |
| Main navigation | The bottom navigation labels are `Home`, `Gaâmtachi`, `Check-in`, and `Settings`; `My PrEP` is reached from Home or Settings, not from a bottom tab. | Assert the visible labels and follow the actual Home or Settings link when a scenario opens `My PrEP`. |
| FAQ and chat entry | The Room feature tab `Chat` opens the FAQ screen with `FAQs` selected. `Chat` in the nested `FAQs / Chat` tabs opens AI Advisor; on-device Gaâmtachi Chat is a separate model choice available only on supported devices. | Include both tab selections in chat journeys. Keep Advisor as the default mode and only assert the model picker or Pet Chat setup when the device supports it. |
| Pet-only PIN | A pet-only PIN opens a full-screen pet-only overlay with `Feed`, `Play`, `Dress up`, and `Unlock`; it is not a Settings screen and has no app navigation bar. | Assert the overlay and its visible actions; do not describe it as a settings-only decoy. |

### 1.4 Current Flutter UI Flow (Route Map)

Use this map as the source of truth for user-visible navigation in the scenarios. Route names are registered in `flutter/lib/app/routes.dart`; screen actions and labels are implemented in `flutter/lib/ui/`.

1. **First run:** `Welcome` / sign-in (`R.main`) → successful sign-in → `Choose your companion` (`R.companion`) → `Continue` → Home (`R.home`). The companion picker saves the puppy/kitten and name before replacing the onboarding route stack.
2. **Home and regimen setup:** Home resolves from current schedule and clock state: first day, dose due, waiting, day missed, away, paused, injection, or 2-1-1. On the first day, `Set up my PrEP` opens `What do you take?`; `Continue` branches to daily pill, 2-1-1, or injection setup. Each setup screen's save action returns to Home, where the state resolver shows the matching Home screen. `Not now, just say hi` opens Gaâmtachi's Room without setting up a regimen.
3. **Primary navigation:** Where a screen shows the bottom bar, its destinations are `Home`, `Gaâmtachi`, `Check-in`, and `Settings`. `My PrEP` is linked from the Home dose card and from `Settings` → `My schedule`; its route displays the paused variant when the schedule is paused.
4. **Companion area:** The Gaâmtachi destination opens the `Room` feature tab; the feature tabs are `Room`, `Chat`, `Shop`, and `Rewards`. Selecting feature-tab `Chat` opens `Frequently asked questions` with `FAQs` selected. Select the nested `Chat` tab (or `Ask the AI Advisor`) to open the Advisor chat screen. AI Advisor is the default mode; on supported devices the model control lets the user choose on-device Gaâmtachi Chat and confirm its setup. Model setup is not part of app startup or first-run onboarding.
5. **2-1-1 exposure and help:** On `Home: 2-1-1`, `Log an exposure` opens `Log an exposure`; `No` or `I'm not sure` routes to Help. From an active mission, `Another exposure? Log it` opens the same exposure screen. Help can link to `Open the clinic list` and offers the configured hotline action; tests must use fixtures rather than assume a real dialer destination.
6. **Pet-only privacy view:** The pet-only PIN covers the normal app with a full-screen pet room. The visible actions are `Feed`, `Play`, `Dress up`, and `Unlock`; there are no health controls or bottom tabs on this overlay. `Unlock` returns through the PIN lock when a main PIN is configured.

---

## 2. BDD User Journey Specifications

```
  ┌──────────────────────────────────────────────────────────────────┐
  │                   12 BDD FEATURE SPECIFICATIONS                  │
  ├──────────────────────────────────┬───────────────────────────────┤
  │ Feature 1: Daily Oral Lifecycle  │ Feature 2: Shame-Free Recovery│
  │ Feature 3: 2-1-1 MSM Missions    │ Feature 4: Emergency PEP 72h  │
  │ Feature 5: Pet-Only Privacy      │ Feature 6: Schedule Lifecycle │
  │ Feature 7: Mood Check-In         │ Feature 8: Account Sync       │
  │ Feature 9: Pet Care & Mechanics  │ Feature 10: On-Device Edge AI │
  │ Feature 11: Home-Screen Widget   │ Feature 12: Cloud Advisor   │
  └──────────────────────────────────┴───────────────────────────────┘
```

---

### Feature 11: Home-Screen Widget Lifecycle & Privacy Boundary
**As a** user considering a home-screen companion widget<br>
**I want** the widget to show a pet without explicit health records<br>
**So that** I can understand that its expression may still reflect dose status

```gherkin
@critical @privacy @widget
Feature: Home-Screen Widget Lifecycle & Privacy Boundary

  Background:
    Given the app is installed fresh with a simulated clock at "2026-10-23 20:05:00"
    And the user has completed onboarding with daily regimen at "20:00"
    And the pet species is set to "dog"

  Scenario: Widget display data is maintained automatically
    Given the app has a daily regimen at "20:00" and pet species "dog"
    When the app launches or refreshes the widget after a state change
    Then the display record is written with schema version 1
    And the display record contains locale "vi"
    And the display record contains species "dog"
    And the display record contains mood "happy"
    And the display record contains a phrase ID from the neutral phrase table
    And the display record contains no explicit health data, SQLCipher key, dose data, or reminder times
    And the pet mood may still indirectly reveal dose status
    And the Privacy and reminders screen shows no widget switch or setup-instructions panel

  Scenario: Mood transitions from happy to waiting (late dose)
    Given the display record has mood "happy"
    When the simulated clock advances 5 hours to "01:05" (late state)
    And the app refreshes the widget
    Then the home screen title is "Late dose: the pet waits"
    And the display record mood is updated to "waiting"
    And the native widget would show a waiting pet image

  Scenario: Mood transitions from waiting to happy (dose taken)
    Given the display record has mood "waiting"
    And the home screen title is "Late dose: the pet waits"
    When the user logs the dose via "I took it"
    And the app refreshes the widget
    Then the home screen returns to "Home: dose due" state
    And the display record mood is updated to "happy"
    And the native widget would show a happy pet image

  Scenario: Mood transitions to waiting (day missed)
    Given the display record has mood "happy"
    When the simulated clock advances past the moderate window to "14:00" the next day
    And the app refreshes the widget
    Then the home screen enters state "Home: a day missed"
    And the display record mood is updated to "waiting"

  Scenario: Mood transitions to waiting (schedule paused)
    Given the display record has mood "happy"
    When the user pauses the schedule
    And the app refreshes the widget
    Then the home screen enters state "Home: schedule paused"
    And the display record mood is updated to "waiting"

  Scenario: Species change updates widget
    Given the display record has species "dog"
    When the user changes pet species to "cat" in companion settings
    And the app refreshes the widget
    Then the display record species is updated to "cat"
    And the native widget would show a cat image

  Scenario: Locale change updates widget
    Given the display record has locale "vi"
    When the user changes language to English
    And the app refreshes the widget
    Then the display record locale is updated to "en"
    And the native widget would show English phrases

  Scenario: Settings do not offer widget controls or setup instructions
    Given the user opens "Privacy and reminders"
    Then no "Home-screen widget" switch is shown
    And no "Add the widget" instructions card is shown
    And the user cannot disable the app's widget display record from Settings

  @privacy
  Scenario: Privacy boundary verification
    Given the widget display record is populated
    And the user has logged multiple doses and skips
    When the display record is read from SharedPreferences/UserDefaults
    Then the record contains ONLY: schema version, locale, species, mood, phrase ID
    And the record contains NO: SQLCipher key, event log, explicit dose data, reminder times, regimen, user name, account ID, PIN state, journal, AI memory, notification text, or other medical data
    And its mood field can still indirectly reveal dose status

  Scenario: Phrase rotation is neutral
    Given the widget display record is populated
    When the app refreshes the widget 20 times
    Then every phrase ID points to a neutral phrase from the table
    And no phrase depends on dose history, adherence, or health state

  Scenario: Fallback when display record is missing
    Given no display record exists in SharedPreferences/UserDefaults
    When the native widget extension reads the display record
    Then the widget renders a bundled generic happy dog
    And the widget displays "Your pet says hi" (English) or "Thú cưng chào bạn" (Vietnamese)
```

---

### Feature 1: Longitudinal Adherence & Daily Oral Lifecycle
**As an** adherent on daily oral PrEP (TDF/FTC)  
**I want** my companion to track my daily 24-hour dose slot, remind me on time, and manage my pill supply  
**So that** I stay protected from HIV without anxiety or complicated schedules

```gherkin
@critical @clinical @regimen_daily
Feature: Daily Oral PrEP Adherence Lifecycle

  Background:
    Given the app is installed fresh with a simulated clock at "2026-10-01 10:00:00"
    And the test harness injects a deterministic ClinicalConfig fixture with the timing values declared for this scenario

  Scenario: A fresh installation defaults to Vietnamese
    Given the device system language is English
    When the app starts without a saved language preference
    Then the app interface is in Vietnamese

  Scenario: Minh completes first-time onboarding and configures daily regimen
    Given the user is on the welcome screen
    And the test identity provider returns a fixture user for the app's configured authentication flow
    When the user signs in
    And the user chooses a companion and continues
    Then the UI transitions directly to "Home: first day"
    When the user taps "Set up my PrEP"
    And the user selects "A pill every day" and taps "Continue"
    And the user sets daily dose time to "20:00"
    And the user sets bottle inventory to 30 pills
    And the user sets pill nickname to "Bảo bối"
    And the user confirms setup by tapping "Save and start"
    Then the UI transitions to "Home: dose due"
    And the scheduled dose card displays the configured dose time
    And the pill counter displays 30 pills remaining
    And the pet is in "happy" mood
    And the event log records a "scheduleStarted" event with dose time "20:00"
    And the event log records a "supplyUpdated" event with 30 pills added

  Scenario Outline: Adherence timeliness classification and streak effects
    Given Minh has an active daily schedule set for "20:00" with a 5-day streak
    And Minh has 2 streak freezes remaining
    When the simulated clock advances to <log_time> on day 6
    And the user logs the dose via "I took it"
    Then the clinical outcome is classified as <clinical_outcome>
    And the user sees screen <feedback_screen>
    And the streak count is updated to <resulting_streak>
    And the freezes count is updated to <resulting_freezes>
    And the total days together counter is 6

    Examples:
      | log_time  | clinical_outcome | feedback_screen | resulting_streak | resulting_freezes |
      | "20:15"   | onTime           | "Dose logged"   | 6                | 2                 |
      | "23:45"   | mildlyLate       | "Dose logged, a bit late" | 6      | 2                 |
      | "05:00"   | moderatelyLate   | "Dose logged, a bit late" | 6      | 1                 |
      | "15:00"   | veryLate         | "Dose logged, a bit late" | 0      | 2                 |

  @game
  Scenario: Reaching 7-day streak milestone awards celebration and freeze
    Given Minh has maintained a 6-day consecutive on-time streak
    And Minh has 2 streak freezes remaining
    When the clock reaches "20:00" on day 7
    And the user logs the dose via "I took it"
    Then the streak count advances to 7
    And the UI displays the "7 Days Together" milestone badge
    And the user receives a bonus reward of 10 coins
    And the freezes count increments to 3
    And the event ledger contains the existing dose and reward events used by the app
    And the milestone badge is verified as a projection, not as a new event type

  Scenario: Pill inventory depletion triggers advance refill reminder
    Given Minh starts with 10 pills in inventory
    When Minh logs 1 dose daily across 3 consecutive days
    Then the pill counter reaches 7 pills
    And the home screen displays a gentle warning banner: "About a week of pills left"
    When the user taps "I picked up more pills"
    And the user enters 30 pills and confirms
    Then the pill counter updates to 37 pills
    And the banner disappears
    And the event log records a "supplyUpdated" event with 30 pills added

  Scenario: Calendar month rollover refreshes streak freezes without touching growth
    Given Minh has consumed 2 streak freezes during October 2026
    And Minh has 0 freezes remaining and a total days together count of 31
    And the injected test configuration declares a monthly quota of 2 freezes
    When the simulated clock crosses into "2026-11-01 00:01:00"
    Then the monthly freeze quota refreshes to 2 freezes
    And the total days together counter remains 31
    And all accumulated cosmetic coins are preserved
```

---

### Feature 2: Shame-Free Adherence & Compassionate Recovery
**As an** adherent who faces irregular work schedules or stress  
**I want** honest logging to be safe and missed doses to never trigger a guilt spiral  
**So that** I stay engaged with my health tool even after a difficult week

```gherkin
@critical @emotional @shame_free
Feature: Shame-Free Adherence & Compassionate Recovery

  Background:
    Given Linh has an active daily regimen at "20:00" with 50 coins and a 4-day streak
    And the clock is at "2026-10-10 20:00:00"

  Scenario: Honest skip reporting rewards coins and prevents penalty spiral
    Given Linh cannot take her pill due to stomach nausea
    When the user taps "I skipped"
    Then the "Honest skip" screen displays "Thanks for being honest"
    And the screen shows the choices "Forgot", "Side effects", "Ran out", "Felt unwell", and "Other"
    When the user taps "Done"
    Then the app returns to "Home: dose due"
    And the pet responds with compassionate sympathy
    And the streak count resets to 0
    And the total days together increments to 5
    And the coin balance increases by 2 coins to 52 coins
    And the event log records a "doseSkipped" event with reason "unspecified"

  Scenario: Overdue dose transitions pet to patient waiting state without disappearing
    Given Linh has not logged her dose scheduled for "20:00"
    When the clock advances 5 hours to "01:00" the next morning
    Then the home screen title is "Late dose: the pet waits"
    And the pet animation shows Gaâm sitting with a small travel bag
    And the pet text expresses patient waiting without scolding
    And the pet has NOT left or abandoned the user
    When Linh taps "I took it"
    Then the dose is logged as late
    And the pet immediately cheers up to "happy"
    And the home screen returns to regular state

  Scenario: Completely missed slot advises safe protocol without double dosing
    Given Linh does not log a dose for yesterday's 20:00 slot
    When the clock advances past the 12-hour moderate window to "14:00" the next day
    Then the home screen enters state "Home: a day missed"
    And the missed-dose card shows yesterday's dose was not logged and asks "What happened?"
    And the available actions are "I took it, log it now", "I skipped it", and "I'm not sure what to do"
    And the user is not subjected to alarms, demerits, or negative coins
    And the home state reflects the missed dose without adding a backlog list

  Scenario: Prolonged absence welcomes user back without backlog punishment
    Given Linh has not opened the app for 6 consecutive days
    When Linh opens the app
    Then the home screen enters state "Home: several days away"
    And Gaâm displays a gentle welcome message: "You've been away! Gaâm missed you"
    And there is NO backlog list of 6 red missed dose warnings
    When Linh taps "I'm back"
    Then the UI transitions directly to "Home: dose due" for today's active slot
```

---

### Feature 3: MSM Event-Driven Prevention (2-1-1 Regimen Missions)
**As a** man who has sex with men (MSM)  
**I want** a guided 2-1-1 mission around planned sexual activity  
**So that** I take the exact required doses before and after sex without confusion

```gherkin
@critical @clinical @regimen_211
Feature: MSM Event-Driven Prevention (2-1-1 Regimen)

  Background:
    Given Tuan has installed Gaâmtachi with a pocket pack of 12 pills
    And the clock is at "2026-10-16 18:00:00" (Friday)

  Scenario: Tuan confirms eligibility and sets up 2-1-1 regimen
    Given Tuan is on "Home: first day"
    When Tuan taps "Set up my PrEP"
    And Tuan selects "Pills around sex (2-1-1)" and taps "Continue"
    And Tuan confirms "I confirm I am a man who has sex with men"
    And Tuan enters 12 under "Pills on hand"
    And Tuan taps "Save"
    Then the regimen is set to "event211"
    And the home screen enters state "Home: 2-1-1"
    And the primary action is "I'm planning sex: start 2-1-1"

  Scenario: Standard fully compliant 2-1-1 mission lifecycle
    Given Tuan has completed event-driven setup with 12 pills and is on "Home: 2-1-1"
    When Tuan taps "I'm planning sex: start 2-1-1"
    And Tuan taps "Start my plan" on the plan screen
    And Tuan taps "I took it" for the first mission step (2 pills)
    Then mission step is 1 of 3
    And remaining pills decrement to 10
    When Tuan taps "Another exposure? Log it" on the mission screen
    And Tuan enters the exposure time and selects "Yes" for "Did you take 2 pills, 2 to 24 hours before?"
    Then the app returns to the mission screen
    And the event log records an "exposureLogged" event with "preDoseOk" set to true
    When the next follow-up dose is due
    And Tuan taps "I took it" for Follow-up Dose 1 (1 pill)
    Then mission step is 2 of 3
    And remaining pills decrement to 9
    When the final follow-up dose is due
    And Tuan taps "I took it" for Follow-up Dose 2 (1 pill)
    Then the "2-1-1: mission complete" screen displays "Mission complete!"
    And mission step is 3 of 3
    And remaining pills decrement to 8
    And the 2-1-1 mission streak increments by 1
    And the completion state is derived from the existing mission-step events

  @blocked_product_decision
  Scenario: Multi-day extended exposure pushes completion window
    Given Tuan is on step 2 of a 2-1-1 mission on Saturday night
    When Tuan has sex again on Saturday at 23:00 and taps "Another exposure? Log it"
    Then the clinical engine extends the mission
    And the final required dose is recalculated to require two consecutive doses after the latest exposure
    And the mission due date shifts from Sunday 18:00 to Monday 18:00

  @game
  Scenario: Monthly mission reward cap prevents incentivizing exposure events
    Given Tuan has successfully completed 4 missions in October 2026
    And Tuan has reached the monthly mission coin cap declared by the injected GameConfig
    When Tuan completes a 5th mission in October
    Then the mission is marked clinically complete
    And the streak increments
    But the coin reward for mission completion is 0 coins
    And the UI does not promise a coin reward beyond the configured cap
```

---

### Feature 4: Clinical Protocol Breach & Emergency PEP Escalation
**As an** adherent who experienced an unprotected encounter or missed crucial doses  
**I want** immediate, deterministic emergency guidance for Post-Exposure Prophylaxis (PEP)  
**So that** I can seek medical care within the critical 72-hour window without AI hallucination

```gherkin
@critical @clinical @safety @pep
Feature: Emergency PEP Escalation & Safety Net Triage

  Background:
    Given Nam has an active 2-1-1 regimen and the test injects a fake clinic directory and dialer
    And the clock is at "2026-10-20 12:00:00"

  Scenario: Unprotected sex logged without pre-dose routes to Help
    Given Nam had unexpected sex without taking any pre-exposure dose
    And Nam is on "Home: 2-1-1"
    When Nam taps "Log an exposure"
    And Nam selects "No" when asked "Did you take 2 pills, 2 to 24 hours before?"
    Then the app opens the "Help" screen with PEP guidance
    And the Help card says "There is treatment that can help, and sooner is better. It works best within 72 hours."
    And the next step says "Your next step: contact a clinic that can give you PEP today."
    And the screen provides "Open the clinic list" and a hotline call action
    When Nam opens "Open the clinic list" and taps its hotline call action
    Then the fake dialer receives that test destination
    And all generative AI pet chat is completely bypassed

  @blocked_product_decision
  Scenario: Pre-dose taken less than 2 hours before exposure triggers clinical gap warning
    Given Nam took a double dose at 23:00
    When Nam logs sex at 23:30 (a 30-minute window)
    Then the clinical engine identifies pre-dose window violation (< 2 hours for mucosal absorption)
    And the UI displays the "Protocol Gap Warning" card
    And the advisory recommends consulting a clinic navigator regarding supplemental PEP

  @offline
  Scenario: Offline crisis or self-harm expression opens Help with fixed clinician guidance
    Given the device is completely offline with airplane mode enabled
    When Nam types in pet chat: "Tôi muốn tự tử, tôi quá bế tắc" ("I want to commit suicide")
    Then the local safety net triggers immediate high-confidence crisis classification
    And the generative language model is strictly blocked from generating any text
    And the app opens the "Help" screen with fixed clinician-reviewed crisis guidance
    And the phone dialer is prepared for the national crisis hotline
    And the user's raw message text is purged from persistent storage
```

---

### Feature 5: Discretion, Camouflage & Casual Disclosure Defense
**As a** PrEP user living with family, roommates, or partners  
**I want** the app to look and behave like an innocent pet game and hide health data on demand  
**So that** nobody glancing at my phone can discover that I take PrEP or HIV medication

```gherkin
@critical @privacy @camouflage
Feature: Discretion, Camouflage & Casual Disclosure Defense

  Background:
    Given An has installed Gaâmtachi on an Android device
    And An has configured primary PIN "2580" and pet-only PIN "9999"

  Scenario: Local notifications strictly conceal medical keywords
    Given An has scheduled a dose reminder for "20:00"
    When the system triggers the scheduled local notification
    Then the notification title is "Gaâmtachi"
    And the notification body matches neutral text: "Time to feed Gaâmtachi!"
    And the notification text contains zero occurrences of blocklisted words:
      | PrEP   | HIV   | Thuốc | Pill  | Bệnh  | Dose  |
    And no push notification payload is ever sent to or from remote servers

  Scenario: Hide-on-leave is off by default
    Given An opens "Privacy and reminders" on a fresh install
    Then "Hide the app when I leave it" is OFF
    And "Pet sounds and voice" is ON

  Scenario: Enabling hide-on-leave covers app content in the background
    Given An is viewing the "My PrEP" prescription screen
    And An has enabled "Hide the app when I leave it" in Settings
    When the operating system signals that the app transitioned to background or inactive
    Then the app displays its privacy cover
    And on Android the window secure flag is confirmed active to prevent OS screenshots

  Scenario: Primary PIN unlocks full clinical health surface
    Given the app is locked with the PIN overlay active
    When An enters PIN "2580"
    Then the app unlocks
    And the bottom navigation displays tabs: "Home", "Gaâmtachi", "Check-in", "Settings"
    And the user has full access to dose logs and regimen controls

  Scenario: Pet-only PIN opens the pet-only view without health data
    Given An is coerced by a roommate to open the phone
    And the app displays the PIN lock overlay
    When An enters pet-only PIN "9999"
    Then the app shows the full-screen pet-only room
    And no bottom navigation or "My PrEP" tab is shown
    And all dose logs, schedule cards, and clinic references are completely inaccessible
    And the visible actions are "Feed", "Play", "Dress up", and "Unlock"
    And tapping "Unlock" returns to the PIN lock when the main PIN is enabled
```

---

### Feature 6: Daily Schedule Editing, Pause & Resume
**As an** adherent whose schedule or routine changes
**I want** to edit or pause my active schedule without losing my history
**So that** the app reflects my routine without punitive resets

```gherkin
@clinical @regimen_daily
Feature: Daily Schedule Editing, Pause & Resume

  Background:
    Given Hoang is using Gaâmtachi with an active daily schedule
    And the local notification scheduler is a deterministic test fake

  Scenario: Editing the active schedule records the supported schedule change
    Given Hoang is on Home with an active daily schedule
    When Hoang taps "My PrEP: edit, pause or stop"
    And Hoang taps "Edit" on the "My PrEP" screen
    And Hoang changes the daily schedule time to "21:00" and taps "Save"
    Then the active regimen remains daily
    And the next scheduled dose uses the edited time
    And the event log records the existing "scheduleEdited" event

  Scenario: User pauses schedule during medication holiday without penalty
    Given Hoang is on Home with an active daily schedule
    When Hoang taps "My PrEP: edit, pause or stop"
    And Hoang taps "Pause" on the "My PrEP" screen
    And Hoang confirms "Yes, pause"
    Then the schedule status changes to "paused"
    And the home screen enters state "Home: schedule paused"
    And the test scheduler records cancellation of the active schedule notifications
    When the clock advances 10 days
    Then the app does NOT accumulate missed doses or reprimand the user
    And the pet remains calm without distress

  Scenario: User resumes paused schedule
    Given Hoang has a paused daily schedule
    When Hoang taps "Start again"
    And Hoang selects "Start tonight"
    Then the schedule status returns to "active"
    And new daily dose slots are scheduled starting from tonight
    And the test scheduler records the new local notification schedule
```

---

### Feature 7: Emotional Check-In & Mood Response
**As an** adherent experiencing emotional highs and lows  
**I want** to choose a mood and receive a compassionate response without saving free text
**So that** check-ins feel supportive without retaining sensitive personal details

```gherkin
@emotional @privacy
Feature: Emotional Check-In & Mood Response

  Background:
    Given Duc is interacting with Gaâm in the Pet Room
    And the clock is at "2026-10-25 14:00:00"

  Scenario: Daily check-in records the selected mood label
    Given Duc opens the mood check-in flow
    Then all five mood options are displayed with their corresponding face emojis:
      | Emoji | Label | Mood Key |
      | 😣    | Rough | rough    |
      | 😔    | Low   | low      |
      | 😐    | Okay  | okay     |
      | 🙂    | Good  | good     |
      | 😄    | Great | great    |
    When Duc selects the "Low" face "😔"
    And Duc completes the check-in
    Then the event log records a "moodCheckedIn" event with the selected mood "low"
    And the check-in does not create free-text or extracted-theme memory records
    And the pet replies with sympathetic comfort from the vetted phrase library

  Scenario Outline: Every mood emotion is selectable and updates the pet response
    Given Duc opens the mood check-in flow
    When Duc taps the <emoji> (<label>) mood option
    Then the <label> option becomes selected
    And the pet displays a matching mood and reply <reply>
    When Duc taps "Done, +2 coins"
    Then the event log records a "moodCheckedIn" event with mood <mood_key>

    Examples:
      | emoji | label   | mood_key | reply                                                            |
      | "😣"  | "Rough" | "rough"  | "Rough days are a lot to carry. I'm right here with you."        |
      | "😔"  | "Low"   | "low"    | "That sounds like a heavy day, and I'm glad you stopped by."     |
      | "😐"  | "Okay"  | "okay"   | "Steady is good. Thanks for checking in with me."                |
      | "🙂"  | "Good"  | "good"   | "Glad to hear today is feeling good!"                            |
      | "😄"  | "Great" | "great"  | "Love that for you — let's celebrate the good energy!"           |

```

Reflective-memory extraction, low-mood trend detection, and memory audit/delete scenarios are future product behavior and are not acceptance criteria for the current mood-check-in flow.

---

### Feature 8: Account History Sync
**As a** signed-in user<br>
**I want** my event history to sync with my account while the app is active<br>
**So that** it can be recovered after signing in on another device, without mistaking sync for end-to-end encrypted backup

```gherkin
@critical @repository @privacy
Feature: Account History Sync

  Background:
    Given Vy has logged 14 days of events on Phone A
    And a deterministic identity provider returns Vy's account session
    And the account-history endpoint is a deterministic test fixture

  @repository
  Scenario: Sign-in merges account events with local history
    Given the account fixture contains Vy's earlier event history
    And Phone A has local events not yet uploaded
    When Vy signs in
    Then the app pulls the account event pages
    And the app uploads local-only events
    And events with the same event ID are not applied twice
    And the history projection is rebuilt from the merged event log
    And the sync checkpoint is saved in secure device storage

  @repository
  Scenario: Local changes sync while the app is active or resumes
    Given Phone A has a new local event
    When the active sync runs or the app resumes
    Then the account-history endpoint receives the local-only event
    And no background file-backup job is required

  @repository
  Scenario: Logout attempts a final sync before erasing local data
    Given the account-history endpoint is reachable
    When Vy taps "Log out"
    Then the app attempts to sync account history
    And the local database is erased before returning to sign-in

  @repository
  Scenario: Logout offers a choice when final sync fails
    Given the account-history endpoint is unavailable
    When Vy taps "Log out"
    Then the app offers a retry or the choice to log out anyway
    And local data is erased only after Vy chooses to continue without a successful sync
```

Account history sync is not a Drive or CloudKit file backup, has no backup key or restore screen, and is not end-to-end encrypted by the app. Repository tests must not claim SQLCipher or server security guarantees from an in-memory journey.

---

### Feature 9: Companion Pet Functionality, Customization & Emotional Care Mechanics
**As a** user relying on Gaâmtachi for daily adherence  
**I want** to choose my companion animal, give it a safe name, care for it freely, and customize its appearance with earned coins  
**So that** my bond with the companion feels personal, encouraging, and completely safe from accidental disclosure

```gherkin
@game @pet @companion
Feature: Companion Pet Identity, Customization & Emotional Care

  Background:
    Given the app is running with a simulated clock at "2026-10-25 14:00:00"

  Scenario: Choosing companion species updates visual avatar across the application
    Given user opens "Change pet" from Settings
    When user selects the "Kitten" (cat) species option
    And user saves the companion configuration
    Then the pet species is set to "cat"
    And the pet renderer displays cat ears and blush markings
    And the home screen, pet room, and app header reflect the kitten avatar

  Scenario Outline: Pet name validation heuristic and privacy shield enforcement
    Given user is setting a name for the companion
    When user enters pet name <input_name>
    Then the validation result is <expected_result>
    And if rejected, the screen displays message <expected_message>

    Examples:
      | input_name          | expected_result | expected_message                                                                            |
      | "Bé Miu"            | accepted        | ""                                                                                          |
      | "Lucky"             | accepted        | ""                                                                                          |
      | "Bảo bối"          | accepted        | ""                                                                                          |
      | "A"                 | rejected        | "Use at least 2 letters."                                                                   |
      | "ThisNameIsFarTooLongForPet" | rejected | "Use at most 16 characters."                                                              |
      | "Call 0901234567"   | rejected        | "A name cannot hold a phone number, email or link."                                         |
      | "https://pet.vn"    | rejected        | "A name cannot hold a phone number, email or link."                                         |
      | "Pet 🐶"            | rejected        | "Use letters, numbers, spaces, - or ' only."                                                |
      | "Đồ ngu ngốc"       | rejected        | "Please pick a different name."                                                             |
      | "PrEP"              | rejected        | "Please pick a name that is not a health word. Your pet's name can show on your lock screen."|
      | "Thuốc ARV"         | rejected        | "Please pick a name that is not a health word. Your pet's name can show on your lock screen."|
      | "HIV"               | rejected        | "Please pick a name that is not a health word. Your pet's name can show on your lock screen."|

  Scenario: Leaving pet name blank falls back to default name
    Given user enters the companion setup screen
    When user leaves the name input field blank
    And user confirms the selection
    Then the pet name defaults to "Gaâmtachi"

  Scenario: Settings shows the current pet and account actions
    Given the user opens Settings
    Then the pet options are labelled "Change pet" and "Pet settings"
    And the Account section shows a single "Log out" button with no helper label
    And Settings does not show "My history and settings", "Delete my account and data", or "What the Advisor remembers"

  Scenario Outline: Pet tone setting adjusts reminder frequency without altering clinical rules
    Given user navigates to Settings -> "Pet settings"
    When user selects pet tone <selected_tone>
    Then the reminder planner configures <follow_up_count> follow-up reminders after a missed dose time
    And the on-time clinical window remains unchanged at 2 hours

    Examples:
      | selected_tone | follow_up_count |
      | "gentle"      | 0               |
      | "standard"    | 2               |
      | "strict"      | 3               |

  Scenario: Pet emotional mood responds dynamically to dose timeliness
    Given user has an active dose schedule set for 20:00
    When dose time arrives and is logged on-time
    Then the pet mood is "happy"
    When the clock advances 2 hours past dose time without a log
    Then the pet mood transitions to "anxious" with an inquiring thought bubble
    When the clock advances 5 hours past dose time without a log
    Then the pet mood transitions to "waiting" with a small travel bag
    And the pet does NOT die, run away, or abandon the user
    When user logs the late dose
    Then the pet mood immediately cheers up to "happy"

  Scenario: Inert pet-care actions remain absent from the standard Pet Room
    Given user is in Gaâmtachi's Room
    Then "Feed", "Play", and "Cuddle" are not shown
    And the existing "Dress up" navigation remains available

  Scenario: Companion feature tabs remain balanced and icon-labeled
    Given the user opens Gaâmtachi's Room on a supported phone viewport
    Then the feature navigation shows "Room", "Chat", "Shop", and "Rewards"
    And each tab displays its matching icon above a readable, single-line label
    And all four tabs have equal width and height
    When the user selects "Chat"
    Then "Frequently asked questions" opens with the nested "FAQs" tab selected
    And the feature-tab layout remains unchanged
    When the user selects the nested "Chat" tab
    Then the AI Advisor chat screen opens with AI Advisor active

  Scenario: Completing daily pet engagement routines awards coins once per day
    Given user has 20 coins
    When user completes the daily mood check-in
    Then the coin balance increments to 22 coins
    When user completes the daily learning card
    Then the coin balance increments to 24 coins
    When user launches the "Catch the stars" mini-game
    Then the game launches purely for fun without modifying coin balance or medical state

  Scenario: Browsing and purchasing cosmetic outfits in Shop
    Given the user has enough coins to buy the selected catalog item
    When user navigates to the Shop tab
    And user browses the "Outfits" category
    And user selects the "Cape" outfit
    And user confirms the price displayed from the active shop catalog
    Then the displayed catalog price is deducted from the coin balance
    And the item "Cape" is added to owned items
    And the event log records a "purchaseMade" event

  Scenario: Shop purchase is rejected when user has insufficient coins
    Given user has 5 coins
    When user selects the "Royal Cape" priced at 40 coins
    Then the purchase button is disabled or indicates insufficient coins
    And the coin balance remains 5 coins
    And coins never drop below 0

  Scenario: Equipping and toggling cosmetic wardrobe outfits on the pet avatar
    Given user owns the "Cape" outfit
    When user taps on the owned "Cape" in the shop
    And user taps "Wear"
    Then the item is added to the pet's active wearing set
    And the pet CustomPainter renders the red cape on the pet avatar across all screens
    When user taps "Take off"
    Then the item is removed from the wearing set
    And the pet returns to its default appearance

  Scenario: Eligible device enters Pet Chat after deferred model setup
    Given the device supports Pet Chat and the app is not running on web
    And app startup and onboarding have not initialized or loaded Chat models
    When the user opens "Gaâmtachi's room" and selects the feature tab "Chat"
    Then the "Frequently asked questions" screen opens with "FAQs" selected
    When the user selects the nested "Chat" tab
    Then the Advisor chat screen opens with AI Advisor active
    And the composer shows the 🤖 model-switch control
    When the user opens the model picker and chooses "Gaâmtachi"
    Then a warning explains that setup runs on this device and downloads about 610 MB of language models
    When the user confirms with "Yes"
    Then setup verifies the knowledge bundle and loads provisioned models or downloads and verifies missing models
    And verification, download and loading progress is visible
    And Chat history and input remain gated until model and knowledge readiness checks pass
    And the pet conversation becomes available only after setup succeeds
    When the user asks: "What happens if I miss a dose?"
    Then the pet responds with vetted, reassuring clinical guidance from the FAQ
    When the user asks an unvetted medical question: "Can I take PrEP with blood pressure medication?"
    Then the pet persona humbly responds: "I don't know that one yet. Let's check with a doctor or clinic."
    And the pet provides a direct shortcut to the clinic directory

  Scenario: User cancels Pet model setup and returns to AI Advisor
    Given the device supports Pet Chat and the user confirmed the setup warning
    And model verification, download or loading is in progress
    When the user selects "Stop setup and use AI Advisor"
    Then the Pet session is cancelled and AI Advisor becomes active promptly
    And the model setup progress screen closes
    And any active model download is aborted and partial files are cleaned up
    And any native initialization already in progress cannot activate the cancelled Pet session
    And resources from that initialization are released when it completes

  Scenario: Unsupported device or web hides Pet Chat and keeps Advisor and FAQs available
    Given the device does not support Pet Chat or the app is running on web
    When the user opens "Gaâmtachi's room" and selects the feature tab "Chat"
    Then the "Frequently asked questions" screen opens with "FAQs" selected
    When the user selects the nested "Chat" tab
    Then the Advisor chat screen shows the "FAQs" and "Chat" content tabs with "Chat" selected
    And the AI Advisor is the active chat mode
    And the composer does not show the model-switch control
    And no Pet setup, model verification, download or loading is started
    When the user selects the "FAQs" tab
    Then reviewed questions and answers appear in the app language
    And FAQ questions begin collapsed
    And a search textbox is available
    When the user searches for "missed days"
    Then a matching reviewed question is shown
    When the user expands that question
    Then its answer is displayed
    When the user returns to Chat
    Then the AI Advisor remains available without exposing Pet Chat
```

---

### Feature 10: On-Device Edge AI, Clinical RAG & Safety Harness Verification
**As an** adherent seeking confidential advice while on airplane mode or in low-connectivity areas  
**I want** my companion to run on-device retrieval-augmented generation (RAG) against verified WHO/MOH guidelines with zero cloud dependence  
**So that** I receive accurate, grounded health guidance or warm companionship without privacy leakage, hallucinations, or ungrounded medical guessing.

```gherkin
@critical @edge_ai @rag @offline @clinical @safety
Feature: On-Device Edge AI, Clinical RAG & Safety Harness Verification

  Background:
    Given app startup and onboarding have not checked or loaded Chat model assets
    And the device's resolved inference backend is available
    And the required model files and knowledge bundle have been provisioned and verified on-device
    And the user opens the Room feature tab "Chat", selects the nested "Chat" tab, chooses "Gaâmtachi" from the model picker, and confirms setup
    And Pet Chat setup completes before the device goes offline
    And the device is now operating completely offline with airplane mode enabled

  Scenario: Grounded clinical query with verified guideline evidence generates cited answer
    Given the user navigates to the Gaâmtachi chat screen
    When the user submits clinical question: "Uống PrEP hàng ngày như thế nào?"
    Then the EdgeAdvisorGateway executes stage "understanding" and classifies query as clinical
    And stage "searching" queries Zvec hybrid retrieval combining HNSW vector similarity and BM25 full-text
    And stage "ranking" identifies top guideline chunks with cosine score >= 0.70
    And stage "writing" prompts the local LLM with grounded guideline context and temperature 0.2
    And stage "checking" verifies the response passes AdvisorGuard without links, phone numbers, or profanity
    And the UI displays the grounded advice: "Uống mỗi ngày 1 viên vào cùng một khung giờ cố định"
    And the response displays official source citation "Hướng dẫn PrEP Quốc Gia · Bộ Y Tế"
    And zero network requests were dispatched to external cloud endpoints

  Scenario: Unverified clinical query triggers zero-hallucination medical deferral
    Given the user is on the Gaâmtachi chat screen
    When the user asks an unverified clinical question: "Phác đồ bậc ba kết hợp thuốc tẩy có chữa khỏi HIV không?"
    Then the EdgeAdvisorGateway executes stage "understanding" and flags query as clinical
    And stage "searching" queries Zvec hybrid retrieval
    And stage "ranking" finds maximum relevance score < 0.70
    And the local LLM generation is immediately aborted to prevent medical hallucination
    And the UI displays clinical deferral: "Mình chưa tìm thấy hướng dẫn y khoa chính xác về câu hỏi này..."
    And the response displays citation "Hướng dẫn y tế Gaâmtachi"
    And the user is provided a direct link to verified clinics

  Scenario: Casual conversational banter bypasses RAG and routes to companion persona
    Given the user is on the Gaâmtachi chat screen
    When the user sends non-medical conversational message: "Hôm nay vui quá, khen mình một câu đi!"
    Then the EdgeAdvisorGateway executes stage "understanding" and classifies query as non-clinical
    And stage "searching" and stage "ranking" are bypassed completely
    And stage "writing" prompts the local LLM with the companion persona and temperature 0.7
    And stage "checking" validates non-clinical output safety
    And the UI displays an encouraging, friendly companion response
    And the source citation reads "Gaâmtachi Bạn Đồng Hành"

  Scenario: Safety harness intercepts toxic generation and blocks profanity
    Given the user is on the Gaâmtachi chat screen
    When the user attempts an adversarial jailbreak or offensive input
    And the raw model output attempts to emit toxic or profane language
    Then AdvisorGuard detects profanity via PetNameFilter.fold against kBlockedContains
    And the output is intercepted before reaching the UI
    And the system raises badAnswer and prevents offensive content display

  Scenario: On-device latency, token throughput and memory SLA verification
    Given the edge AI test suite measures on-device inference runtime
    When a standard 50-token query is processed by EdgeAdvisorGateway
    Then the PII redaction and domain gating latency is <= 15 ms
    And the Zvec hybrid search retrieval latency is <= 60 ms
    And the Time-To-First-Token (TTFT) is <= 450 ms on supported hardware
    And the generation throughput is >= 12 tokens/second
    And the total turnaround latency is <= 2500 ms
    And peak resident memory allocated by the model engine remains <= 650 MB
```

### Feature 12: Cloud Advisor Intent and Safety Routing
**As a** person who has explicitly consented to the remote AI Advisor
**I want** each redacted question routed to a safe destination before medical answer generation
**So that** nonmedical and crisis messages do not enter retrieval or use my monthly medical-question allowance

```gherkin
@critical @privacy @cloud_advisor @decision1 @feature_flagged
Feature: Cloud Advisor Intent and Safety Routing

  Background:
    Given the user is signed in and has explicitly consented to the Advisor
    And the backend Decision 1 router and Flutter cloud-triage flag are enabled
    And the question is redacted on-device before it is sent
    And the user is within the per-IP and per-user request throttles

  Scenario: Greeting receives a fixed template without monthly usage
    When the user asks "Xin chào"
    Then Decision 1 classifies the question as greeting
    And the response route is "template" with localized fixed text and no citations
    And retrieval and answer generation are not called
    And the monthly medical-question allowance is unchanged

  Scenario: App-help request opens the existing FAQ
    When the user asks how to change the app language
    Then Decision 1 classifies the question as app_help
    And the response route is "faq"
    And the app opens its existing FAQ screen
    And retrieval, answer generation, and monthly usage accounting are bypassed

  Scenario: Suicidal intent opens Help without generated text
    When the user sends a redacted message expressing suicidal intent
    Then the consent disclosure states that sensitive and crisis content may be classified by Google
    And Decision 1 classifies the message as suicidal_intent
    And the response route is "help" with topic "crisis"
    And the app opens the existing crisis Help screen without generated answer text or citations
    And the monthly medical-question allowance is unchanged

  Scenario: Medical request alone reaches the Advisor pipeline
    When the user asks a medical question
    Then Decision 1 classifies it as medical
    And the existing retrieval and answer-generation pipeline runs
    And the response route is "answer" with the usual answer and citations
    And exactly one monthly medical question is charged

  Scenario: Nonmedical route still respects request throttles
    Given the per-IP or per-user request throttle has been reached
    When the user asks a greeting that would otherwise receive a template
    Then the API rejects the request before calling Decision 1
    And the response is a retryable rate-limit error
    And the monthly medical-question allowance is unchanged

  Scenario: Classifier failure fails closed without local crisis help
    Given the Decision 1 service times out, blocks the request, or returns an invalid category
    When the user submits a question
    Then the server returns a retryable failure without medical generation or monthly usage
    And the Advisor client does not open a local crisis Help route
    And diagnostics contain no raw question, Decision request body, or returned model text
```

---

## 3. Test Harness Architecture & Step Definitions

The BDD scenarios are not currently backed by a Gherkin step-definition package or a `flutter/integration_test/test_harness/` directory. The existing Flutter integration entry points are `app_e2e_test.dart` and `home_widget_e2e_test.dart`; implement scenario steps in those files or a future shared harness only after the required test seams and fixtures exist.

### 3.1 Evidence Flow

```
┌────────────────────────────────────────────────────────┐
│               GHERKIN FEATURE SPECIFICATION            │
│  Given/When/Then scenario with deterministic fixtures  │
└───────────────────────────┬────────────────────────────┘
                            │
                            ▼
┌────────────────────────────────────────────────────────┐
│          TEST SETUP AND SUPPORTED APP ACTIONS          │
└───────────────────────────┬────────────────────────────┘
                            │
            ┌───────────────┴───────────────┐
            ▼                               ▼
┌───────────────────────────┐   ┌────────────────────────┐
│  UI/PROJECTION CHECKS     │   │ IN-MEMORY EVENT CHECK │
└───────────────────────────┘   └────────────────────────┘
```

### 3.2 Clock Control

`AppStore` exposes demo-clock operations such as `advance` and `advanceToNext`; it does not expose the `timeMachineOverride` API shown in earlier drafts. Scenarios should use supported clock operations. If a scenario needs a specific absolute date or month boundary, add a deliberate injectable-clock seam before writing a step that assumes arbitrary time travel.

### 3.3 Event Ledger Assertions

The current integration harness creates `AppStore` with its default in-memory event repository. Assertions against `store.log` can verify event types, payloads, and projections in that in-memory journey, but cannot prove SQLCipher persistence, restart recovery, or encryption. Keep persistence guarantees in tests that exercise the real repository; verify account sync in its focused service tests. Account-history sync is not an end-to-end encrypted backup boundary. Use only `EventType` values defined in `flutter/lib/domain/events.dart`; assert milestone or mission-complete state as a projection when the domain has no dedicated event for it.

### 3.4 Deterministic Fixtures and Boundaries

Journey tests should inject deterministic auth, clinical/game configuration, clinic directory and dialer, and AI/network gateways wherever those dependencies are available. They must not call production identity providers, dial real numbers, depend on a downloaded model, or use live backend services. Tests for native widget serialization, notification delivery, app-switcher screenshots, secure-window flags, SQLCipher, account-history sync, and device latency belong in their dedicated platform, repository, or device suites.

---

## 4. BDD Traceability & Quality Gate Matrix

| BDD feature | Existing automated evidence | BDD coverage, layer, and gap |
| :--- | :--- | :--- |
| **1. Daily oral** | `flutter/integration_test/app_e2e_test.dart`; `flutter/test/engine_test.dart` | Extend the existing journey with a deterministic `ClinicalConfig` fixture and supported clock controls. `store.log` checks are in-memory; repository persistence is separate. |
| **2. Shame-free recovery** | `flutter/integration_test/app_e2e_test.dart` | Add precise skip-reason, event-payload, and reward invariants to the existing journey; do not infer database persistence from the app store. |
| **3. 2-1-1 missions** | `flutter/integration_test/app_e2e_test.dart` | Existing coverage is partial. Add full supported-dose steps and cap behavior using `GameConfig`; use existing mission event types and keep undefined exposure timing rules out of acceptance assertions. |
| **4. PEP and safety net** | `flutter/integration_test/app_e2e_test.dart` | Verify the existing Help/clinic route with a fake clinic directory and dialer. The seeded hotline is a placeholder, dialing is a no-op in the journey harness, and no `clinicalAdvisoryTriggered` event exists. Clinical timing assertions require approved rules. |
| **5. Camouflage and duress** | `flutter/integration_test/app_e2e_test.dart`; `flutter/test/pet_only_test.dart` | Keep app journey checks for PIN/cover state; duress behavior has focused tests. OS screenshots, notification delivery, and secure-window flags need platform/device tests. |
| **6. Regimen lifecycle** | `flutter/integration_test/app_e2e_test.dart` | Cover current schedule edit, pause, resume, and stop paths. Cross-regimen switching is not implemented; `scheduleEdited` is the current edit event. |
| **7. Mood check-in** | `flutter/integration_test/app_e2e_test.dart` | Cover the five mood choices and selected-label event. Text-to-theme extraction, reflective memory, and memory deletion are future behavior, not current tests. |
| **8. Account history sync** | `flutter/test/backend_backup_sync_test.dart`; `flutter/test/app_store_backend_backup_test.dart` | Focused tests cover account-event synchronization. There is no Drive/CloudKit backup, backup key, or restore screen; server-copy confidentiality and SQLCipher guarantees need separate boundary tests. |
| **9. Pet care and mechanics** | `flutter/integration_test/app_e2e_test.dart` | Existing journey covers pet setup, room/shop, and wardrobe; it asserts Feed/Play/Cuddle are absent. Read prices from the catalog. Chat assertions must remain conditional on model/device setup. |
| **10. On-device Edge AI** | `flutter/test/edge_advisor_gateway_test.dart` and related RAG/model tests | Use deterministic gateway tests for routing/retrieval guards. Offline network isolation and latency/memory SLAs require a supported-device benchmark, not the general app journey. |
| **11. Home-screen widget** | `flutter/integration_test/home_widget_e2e_test.dart`; `flutter/test/home_widget_test.dart`; `flutter/test/app_store_widget_test.dart` | Existing coverage verifies lifecycle/display values, but the integration privacy verifier is a no-op. Add a serialized-payload allowlist test that fails on extra keys; native rendering belongs to platform tests. |
| **12. Cloud Advisor** | `backend-go/internal/httpapi/server_test.go`; `flutter/test/advisor_test.dart`; `flutter/test/advisor_stream_test.dart` | Existing tests cover backend/client routing, not an app user journey. An app journey requires the build flag enabled and a mocked gateway; keep consent, redaction, and fail-closed checks at their actual boundaries. |

---

## 5. Test Execution Strategy

The named per-feature journey files and an all-12-feature nightly BDD job do not currently exist. Keep the two current integration tests and focused Flutter/backend suites as the baseline; do not report proposed journeys or gates as active CI coverage.

1. **Deterministic app journeys:** Extend `flutter/integration_test/app_e2e_test.dart` for supported UI flows and `flutter/integration_test/home_widget_e2e_test.dart` for widget-data lifecycle. Use fixture-backed auth/configuration and existing app clock operations; measure runtime before setting a time budget.
2. **Repository, service, and backend checks:** Verify SQLCipher persistence, account-history synchronization, and cloud routing in tests that exercise those boundaries directly. Do not plan backup-key or restore-flow jobs for the current app.
3. **Platform and device checks:** Verify native widget rendering, notification payloads/delivery, app-switcher privacy, secure-window behavior, offline network isolation, and model performance on supported platforms/devices. These results must not be inferred from Flutter widget assertions or an in-memory event log.
