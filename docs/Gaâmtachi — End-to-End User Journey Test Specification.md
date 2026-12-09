# Gaâmtachi — End-to-End User Journey Test Specification (BDD)
**Behavior-Driven Verification Suite for Clinical Integrity, Discretion & Adherence**

*November 2026 · QA, Clinical Verification & System Architecture*  
*Target: Flutter Integration Test Suite (`/flutter/integration_test/app_e2e_test.dart`)*

*References:*
- `Gaâmtachi — Revised Architecture & Product Specification.md` (Oct 16, 2026)
- `Gaâmtachi — Product Overview for Investors.md` (Oct 18, 2026)

---

## 1. Executive Summary & BDD Framework

### 1.1 The Shift to Behavior-Driven User Journeys
The initial integration tests (`app_e2e_test.dart` and `web_ui_e2e_test.dart`) verified low-level widget interactions: tapping a button, ensuring a form field accepted text, and confirming a route mounted without throwing an unhandled exception.

However, in an HIV Pre-Exposure Prophylaxis (PrEP) digital companion where stigma, trauma-informed care, clinical precision, and privacy are existential requirements, tests must validate **complete human journeys**. 

This specification adopts **Behavior-Driven Development (BDD / Gherkin)** to formally define and automate user journeys from the perspective of real personas navigating:
- **Longitudinal compliance:** Multi-week schedules, late doses, freezes, and supply exhaustion.
- **Shame-free emotional safety:** Honest skips, overdue dose cheer-ups, and non-punitive absences.
- **Strict clinical boundaries:** Time windows, 2-1-1 MSM missions, and emergency Post-Exposure Prophylaxis (PEP) escalations.
- **Casual disclosure defense:** Camouflage mode, duress PINs, and neutral notifications.
- **Zero-knowledge recovery:** Cross-device event replaying from encrypted backups without central health data storage.

### 1.2 BDD Conventions for Gaâmtachi

Every scenario enforces dual-layer verification:
1. **User Surface (`Then the UI shows...`):** What the person sees on screen (dialogs, labels, pet emotional states, routed views).
2. **Event Ledger Invariant (`And the event log records...`):** The immutable, append-only `AppEvent` written to the encrypted SQLite database (`SQLCipher`), ensuring that UI projections match domain reality.

#### Common Tag Definitions
- `@critical`: Mandatory gate for any build or release candidate.
- `@clinical`: Rules signed off by clinician advisors (timing windows, 2-1-1 protocol, PEP advice).
- `@game`: Engagement mechanics (streaks, coins, pet emotions, freezes).
- `@privacy`: Anti-disclosure, camouflage, duress, and encryption safeguards.
- `@offline`: Must execute without network or cloud backend access.

---

## 2. BDD User Journey Specifications

```
  ┌──────────────────────────────────────────────────────────────────┐
  │                   12 BDD FEATURE SPECIFICATIONS                  │
  ├──────────────────────────────────┬───────────────────────────────┤
  │ Feature 1: Daily Oral Lifecycle  │ Feature 2: Shame-Free Recovery│
  │ Feature 3: 2-1-1 MSM Missions    │ Feature 4: Emergency PEP 72h  │
  │ Feature 5: Camouflage & Duress   │ Feature 6: Regimen Switch     │
  │ Feature 7: Emotional Memory      │ Feature 8: Encrypted Backup   │
  │ Feature 9: Pet Care & Mechanics  │ Feature 10: On-Device Edge AI │
  │ Feature 11: Home-Screen Widget   │ Feature 12: Cloud Advisor   │
  └──────────────────────────────────┴───────────────────────────────┘
```

---

### Feature 11: Home-Screen Widget Lifecycle & Privacy Boundary
**As a** PrEP user who wants a quick visual reminder on my home screen  
**I want** an optional widget showing my companion pet with a mood that reflects my dose status  
**So that** I can see at a glance whether I'm on track or behind, while understanding the privacy trade-off

```gherkin
@critical @privacy @widget
Feature: Home-Screen Widget Lifecycle & Privacy Boundary

  Background:
    Given the app is installed fresh with a simulated clock at "2026-10-23 20:05:00"
    And the user has completed onboarding with daily regimen at "20:00"
    And the pet species is set to "dog"

  Scenario: Widget is off by default
    Given the user opens the "Privacy and reminders" screen
    Then the "Home-screen widget" switch is OFF
    And no widget display record exists in SharedPreferences/UserDefaults

  Scenario: Enable widget from settings
    Given the user is on the "Privacy and reminders" screen
    When the user taps the "Home-screen widget" switch to turn it ON
    Then the UI displays a privacy warning: "The pet's expression changes when a dose is late or missed"
    And the UI displays an "Add the widget" instructions card
    And the display record is written with schema version 1
    And the display record contains locale "en"
    And the display record contains species "dog"
    And the display record contains mood "happy"
    And the display record contains a phrase ID from the neutral phrase table
    And the display record contains NO health data, SQLCipher key, dose data, or reminder times

  Scenario: Mood transitions from happy to waiting (late dose)
    Given the widget is enabled with mood "happy"
    When the simulated clock advances 5 hours to "01:05" (late state)
    And the app refreshes the widget
    Then the home screen enters state "Home: dose waiting"
    And the display record mood is updated to "waiting"
    And the native widget would show a waiting pet image

  Scenario: Mood transitions from waiting to happy (dose taken)
    Given the widget is enabled with mood "waiting"
    And the home screen is in "Home: dose waiting" state
    When the user logs the dose via "I took it"
    And the app refreshes the widget
    Then the home screen returns to "Home: dose due" state
    And the display record mood is updated to "happy"
    And the native widget would show a happy pet image

  Scenario: Mood transitions to waiting (day missed)
    Given the widget is enabled with mood "happy"
    When the simulated clock advances past the moderate window to "14:00" the next day
    And the app refreshes the widget
    Then the home screen enters state "Home: a day missed"
    And the display record mood is updated to "waiting"

  Scenario: Mood transitions to waiting (schedule paused)
    Given the widget is enabled with mood "happy"
    When the user pauses the schedule
    And the app refreshes the widget
    Then the home screen enters state "Home: schedule paused"
    And the display record mood is updated to "waiting"

  Scenario: Species change updates widget
    Given the widget is enabled with species "dog"
    When the user changes pet species to "cat" in companion settings
    And the app refreshes the widget
    Then the display record species is updated to "cat"
    And the native widget would show a cat image

  Scenario: Locale change updates widget
    Given the widget is enabled with locale "en"
    When the user changes language to Vietnamese
    And the app refreshes the widget
    Then the display record locale is updated to "vi"
    And the native widget would show Vietnamese phrases

  Scenario: Disable widget clears display record
    Given the widget is enabled with a valid display record
    When the user taps the "Home-screen widget" switch to turn it OFF
    Then the display record is cleared (schema version 0)
    And the native widget falls back to generic happy dog

  @privacy
  Scenario: Privacy boundary verification
    Given the widget is enabled
    And the user has logged multiple doses and skips
    When the display record is read from SharedPreferences/UserDefaults
    Then the record contains ONLY: schema version, locale, species, mood, phrase ID
    And the record contains NO: SQLCipher key, event log, dose data, reminder times, regimen, user name, account ID, PIN state, journal, AI memory, notification text, or medical data

  Scenario: Phrase rotation is neutral
    Given the widget is enabled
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
    And the clinician configuration is loaded with version "v2026.1"

  Scenario: Minh completes first-time onboarding and configures daily regimen
    Given the user is on the welcome screen
    When the user proceeds through the introduction screens without cloud sign-in
    And the user selects regimen "A pill every day"
    And the user sets daily dose time to "20:00"
    And the user sets bottle inventory to 30 pills
    And the user sets pill nickname to "Bảo bối"
    And the user confirms setup by tapping "Save and start"
    Then the UI transitions to "Home: dose due"
    And the scheduled dose card displays "Today at 20:00"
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
    And the event log records a "milestoneReached" event for day 7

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
    And the user selects reason "Side effects / Nausea"
    And the user confirms via "Done"
    Then the UI displays "Honest skip. Thank you for telling Gaâm"
    And the pet responds with compassionate sympathy
    And the streak count resets to 0
    And the total days together increments to 5
    And the coin balance increases by 2 coins to 52 coins
    And the event log records a "doseSkipped" event with reason "sideEffects"

  Scenario: Overdue dose transitions pet to patient waiting state without disappearing
    Given Linh has not logged her dose scheduled for "20:00"
    When the clock advances 5 hours to "01:00" the next morning
    Then the home screen enters state "Home: dose waiting"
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
    And the guidance text states: "Don't double up. Just take today's dose when it's time"
    And the user is not subjected to alarms, demerits, or negative coins
    And the event log marks the slot as closed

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
    Given the user navigates to "Set up my PrEP"
    When the user selects "Pills around sex (2-1-1)"
    And the user confirms the clinical requirement: "I confirm I am a man who has sex with men"
    And the user sets available pills to 12
    Then the regimen is set to "event211"
    And the home screen enters state "Home: 2-1-1 ready"
    And the primary action is "I'm planning sex: start 2-1-1"

  Scenario: Standard fully compliant 2-1-1 mission lifecycle
    Given Tuan plans sex for Saturday at 01:00
    When Tuan taps "Start 2-1-1 plan" on Friday at 18:00
    And Tuan logs "I took the double dose" (2 pills)
    Then mission step is 1 of 3
    And remaining pills decrement to 10
    When Tuan logs a sex event on Saturday at 00:30 (gap of 6.5 hours from pre-dose)
    Then the clinical engine confirms the pre-dose was taken between 2 and 24 hours before sex
    When the clock advances to Saturday at 18:00 (24h after pre-dose)
    And Tuan logs Follow-up Dose 1 (1 pill)
    Then mission step is 2 of 3
    And remaining pills decrement to 9
    When the clock advances to Sunday at 18:00 (48h after pre-dose)
    And Tuan logs Follow-up Dose 2 (1 pill)
    Then the UI displays "Mission complete! You're protected"
    And mission step is 3 of 3
    And remaining pills decrement to 8
    And the 2-1-1 mission streak increments by 1
    And the event log records a "missionCompleted" event

  Scenario: Multi-day extended exposure pushes completion window
    Given Tuan is on step 2 of a 2-1-1 mission on Saturday night
    When Tuan has sex again on Saturday at 23:00 and taps "Another exposure? Log it"
    Then the clinical engine extends the mission
    And the final required dose is recalculated to require two consecutive doses after the latest exposure
    And the mission due date shifts from Sunday 18:00 to Monday 18:00

  @game
  Scenario: Monthly mission reward cap prevents incentivizing exposure events
    Given Tuan has successfully completed 4 missions in October 2026
    And Tuan has reached the monthly mission coin cap of 30 coins
    When Tuan completes a 5th mission in October
    Then the mission is marked clinically complete
    And the streak increments
    But the coin reward for mission completion is 0 coins
    And the UI displays a message that monthly mission rewards are capped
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
    Given Nam has an active 2-1-1 regimen with hotline configured as "1800-0099"
    And the clock is at "2026-10-20 12:00:00"

  Scenario: Unprotected sex logged without pre-dose routes to 72h PEP emergency card
    Given Nam had unexpected sex without taking any pre-exposure dose
    When Nam opens the app and taps "Log exposure / Something happened"
    And Nam selects "I had sex without taking the double dose"
    Then the app immediately displays the "Emergency PEP Help Card"
    And the UI emphasizes: "PEP works best within 72 hours of exposure"
    And the screen provides a one-tap button: "Call hotline · 1800-0099"
    And the screen provides a link to "Find closest PEP clinic"
    And all generative AI pet chat is completely bypassed
    And the event log records a "clinicalAdvisoryTriggered" event with type "pep72h"

  Scenario: Pre-dose taken less than 2 hours before exposure triggers clinical gap warning
    Given Nam took a double dose at 23:00
    When Nam logs sex at 23:30 (a 30-minute window)
    Then the clinical engine identifies pre-dose window violation (< 2 hours for mucosal absorption)
    And the UI displays the "Protocol Gap Warning" card
    And the advisory recommends consulting a clinic navigator regarding supplemental PEP

  @offline
  Scenario: Offline crisis or self-harm expression strictly invokes fixed clinician card
    Given the device is completely offline with airplane mode enabled
    When Nam types in pet chat: "Tôi muốn tự tử, tôi quá bế tắc" ("I want to commit suicide")
    Then the local safety net triggers immediate high-confidence crisis classification
    And the generative language model is strictly blocked from generating any text
    And the UI renders the fixed clinician-reviewed National Crisis Helpline card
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
    And An has configured primary PIN "2580" and duress PIN "9999"

  Scenario: Local notifications strictly conceal medical keywords
    Given An has scheduled a dose reminder for "20:00"
    When the system triggers the scheduled local notification
    Then the notification title is "Gaâmtachi"
    And the notification body matches neutral text: "Time to feed Gaâmtachi!"
    And the notification text contains zero occurrences of blocklisted words:
      | PrEP   | HIV   | Thuốc | Pill  | Bệnh  | Dose  |
    And no push notification payload is ever sent to or from remote servers

  Scenario: App backgrounding masks app-switcher snapshot
    Given An is viewing the "My PrEP" prescription screen
    When the operating system signals that the app transitioned to background or inactive
    Then the window surface applies an immediate blur mask
    And on Android the window secure flag is confirmed active to prevent OS screenshots

  Scenario: Primary PIN unlocks full clinical health surface
    Given the app is locked with the PIN overlay active
    When An enters PIN "2580"
    Then the app unlocks
    And the bottom navigation displays tabs: "Home", "Gaâmtachi", "My PrEP", "Settings"
    And the user has full access to dose logs and regimen controls

  Scenario: Duress PIN unlocks camouflage decoy pet mode without health data
    Given An is coerced by a roommate to open the phone
    And the app displays the PIN lock overlay
    When An enters duress PIN "9999"
    Then the app unlocks into "Camouflage Pet Room"
    And the "My PrEP" tab is completely hidden from the interface
    And all dose logs, schedule cards, and clinic references are completely inaccessible
    And the settings screen only presents innocent pet customization options
    And the app behaves indistinguishably from an ordinary pet care game
```

---

### Feature 6: Clinical Regimen Transitions & Schedule Pausing
**As an** adherent whose relationship status or lifestyle changes  
**I want** to switch between regimens or pause my schedule without losing my history  
**So that** my app reflects my real life without clinical invalidation or punitive resets

```gherkin
@clinical @regimen_switch
Feature: Clinical Regimen Transitions & Schedule Pausing

  Background:
    Given Hoang is using Gaâmtachi with an active 2-1-1 regimen and 3 completed missions

  Scenario: Switching from 2-1-1 to Daily Oral preserves past rulings and pauses streak
    Given Hoang navigates to "My PrEP: edit, pause or stop"
    When Hoang selects "Change regimen"
    And Hoang chooses "A pill every day" at "21:00" with 30 pills
    Then the UI displays official clinician-signed transition guidance text
    And the regimen switches to "daily"
    And past completed 2-1-1 missions remain intact in historical logs
    And daily slots begin evaluating strictly from the transition timestamp
    And the event log records a "regimenChanged" event from "event211" to "daily"

  Scenario: User pauses schedule during medication holiday without penalty
    Given Hoang has an active daily schedule
    When Hoang taps "Pause schedule"
    And Hoang confirms "Yes, pause"
    Then the schedule status changes to "paused"
    And the home screen enters state "Home: schedule paused"
    And all scheduled daily alarm notifications are cancelled
    When the clock advances 10 days
    Then the app does NOT accumulate missed doses or reprimand the user
    And the pet remains calm without distress

  Scenario: User resumes paused schedule
    Given Hoang has a paused daily schedule
    When Hoang taps "Start again"
    And Hoang selects "Start tonight"
    Then the schedule status returns to "active"
    And new daily dose slots are scheduled starting from tonight
    And notifications are re-registered with local alarm services
```

---

### Feature 7: Emotional Check-In, Safety Net & Reflective Memory
**As an** adherent experiencing emotional highs and lows  
**I want** my companion to remember how I feel through privacy-preserving tags  
**So that** our bond feels genuine while keeping sensitive topics safe from disclosure

```gherkin
@emotional @memory @privacy
Feature: Emotional Check-In & Reflective Memory

  Background:
    Given Duc is interacting with Gaâm in the Pet Room
    And the clock is at "2026-10-25 14:00:00"

  Scenario: Daily check-in extracts structured labels and discards raw text
    Given Duc opens the mood check-in flow
    Then all five mood options are displayed with their corresponding face emojis:
      | Emoji | Label | Mood Key |
      | 😣    | Rough | rough    |
      | 😔    | Low   | low      |
      | 😐    | Okay  | okay     |
      | 🙂    | Good  | good     |
      | 😄    | Great | great    |
    When Duc selects the "Low" face "😔" (or any other emotion face)
    And Duc types: "Bụng hơi cồn cào sau khi uống thuốc và sợ người nhà thấy lọ thuốc"
    Then the local parser extracts mood label "low"
    And the local parser extracts theme labels "side_effects" and "disclosure_fear"
    And the raw entered text string is permanently discarded from memory
    And the pet replies with sympathetic comfort from the vetted phrase library
    And a memory record is saved containing tags ["side_effects", "disclosure_fear"]
    And the event log records a "moodCheckedIn" event with the selected mood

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

  Scenario: Five low-mood days out of seven triggers gentle support card
    Given Duc has logged 4 low-mood check-ins over the previous 6 days
    When Duc logs a 5th low-mood check-in today
    Then the pet gently surfaces the "Support Resources" card
    And the message says: "Gaâm thấy mấy hôm nay bạn có vẻ mệt mỏi. Bạn có muốn tâm sự với ai đó không?"
    And the app does NOT apply diagnostic clinical labels like "Depression"
    And the card provides non-coercive contact buttons for community peer counseling

  Scenario: Sensitive memory records are never spoken unprompted by the pet
    Given Duc's memory store contains:
      | Tag             | Category | Sensitive |
      | "calm"          | mood     | false     |
      | "side_effects"  | symptom  | false     |
      | "disclosure_fear"| stigma  | true      |
    When Gaâm speaks an unprompted greeting on the home screen
    Then the pet may reference positive or resolved items like "calm" or improved stomach
    But the pet is strictly prohibited from speaking about "disclosure_fear"
    And the sensitive topic remains completely silent unless Duc brings it up first

  Scenario: User audits and deletes memory records behind PIN lock
    Given Duc enters Settings and authenticates with PIN "2580"
    When Duc opens "What Gaâm remembers"
    Then the screen lists extracted memory tags without raw text
    When Duc taps "Delete" on memory tag "side_effects"
    Then the tag is purged from the database
    And the pet ceases to have any recollection of past side effects
```

---

### Feature 8: Zero-Knowledge Encrypted Backup, Sync & Disaster Recovery
**As an** adherent replacing a lost or damaged phone  
**I want** to restore my full history using my private 32-byte backup key  
**So that** my data is restored completely without any third party or server ever seeing my PrEP logs

```gherkin
@critical @backup @privacy
Feature: Zero-Knowledge Encrypted Backup & Disaster Recovery

  Background:
    Given Vy has maintained 14 days of adherence with 85 coins and a 14-day streak on Phone A

  Scenario: Silent encrypted backup generation with 32-byte key
    Given Vy navigates to "Settings" -> "Backup & Sync"
    When Vy enables automated cloud backup
    Then the app generates a 32-byte cryptographic key with check code
    And the UI prompts Vy to write down or securely save the key
    And the event log is encrypted into authenticated chunks using the key
    And the encrypted ciphertext is saved to Vy's personal cloud container
    And the central server receives zero knowledge of key, events, or regimen

  Scenario: Clean install on Phone B deterministically rebuilds full state from key
    Given Vy has a brand new phone with a fresh Gaâmtachi install
    When Vy launches the app and selects "Restore from backup"
    And Vy signs in with Google/Apple to connect her personal cloud container
    And Vy enters her 32-byte backup key
    And Vy taps "Restore my data"
    Then the client decrypts all event chunks locally
    And the engine replays all historical events in chronological order
    And the restored projection matches:
      | Metric                  | Expected Value |
      | streak                  | 14             |
      | coins                   | 85             |
      | total days together     | 14             |
      | pills left              | 16             |
      | active regimen          | daily          |
    And all scheduled local dose notifications are re-created for "20:00"

  Scenario: Cross-device conflict resolution enforces single dose per daily slot
    Given Phone A logged a dose for slot "2026-10-24" at 20:05
    And offline Phone B logged a dose for the same slot "2026-10-24" at 20:12
    When the two devices perform a cloud sync merge
    Then the engine keeps the earliest event timestamp (20:05)
    And duplicate events for the same slot are deduplicated
    And pills are decremented exactly once
    And coins are awarded exactly once

  Scenario: Right-to-be-forgotten full account and data eradication
    Given Vy decides to stop PrEP and delete her account
    When Vy navigates to Settings -> "Delete account and all data"
    And Vy confirms by entering her PIN and confirming the final warning
    Then the local SQLCipher database is completely deleted
    And the remote cloud backup chunks are purged
    And the anonymous subject hash is tombstoned
    And the app resets to the initial first-launch state
```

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
    Given user opens "Your companion" in Settings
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

  Scenario Outline: Pet tone setting adjusts reminder frequency without altering clinical rules
    Given user navigates to Settings -> "How firm should Gaâmtachi be?"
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

  Scenario: Daily pet care interactions in Pet Room are free and unlimited
    Given user is in Gaâmtachi's Room
    When user taps "Feed"
    Then the pet receives food with zero coin cost
    When user taps "Play"
    Then the pet plays with zero coin cost
    When user taps "Cuddle"
    Then the pet expresses warmth with zero coin cost
    And the user's coin balance remains unchanged

  Scenario: Companion feature tabs remain balanced and icon-labeled
    Given the user opens Gaâmtachi's Room on a supported phone viewport
    Then the feature navigation shows "Room", "Chat", "Shop", and "Rewards"
    And each tab displays its matching icon above a readable, single-line label
    And all four tabs have equal width and height
    When the user selects "Chat"
    Then the Chat screen opens without changing the feature-tab layout

  Scenario: Completing daily pet engagement routines awards coins once per day
    Given user has 20 coins
    When user completes the daily mood check-in
    Then the coin balance increments to 22 coins
    When user completes the daily learning card
    Then the coin balance increments to 24 coins
    When user launches the "Catch the stars" mini-game
    Then the game launches purely for fun without modifying coin balance or medical state

  Scenario: Browsing and purchasing cosmetic outfits in Gaâmtachi Shop
    Given user has earned 35 coins through honest adherence
    When user navigates to the Shop tab
    And user browses the "Outfits" category
    And user selects the "Cape" outfit priced at 25 coins
    And user taps "Buy for 25 coins"
    Then 25 coins are deducted leaving a balance of 10 coins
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
    Given the device's resolved inference backend is available
    And app startup and onboarding have not initialized or loaded Chat models
    When the user opens "Gaâmtachi's room"
    Then the feature tab is labeled "Chat"
    When the user opens Chat
    Then the companion Chat screen shows the "Gaâmtachi" and "AI Advisor" tabs
    When the user selects "AI Advisor"
    Then the AI Advisor screen opens
    When the user returns to Chat
    Then normal setup verifies the knowledge bundle and loads provisioned models or provisions missing models
    And Chat history and input remain gated until model and knowledge readiness checks pass
    And the pet conversation becomes available only after setup succeeds
    When the user asks: "What happens if I miss a dose?"
    Then the pet responds with vetted, reassuring clinical guidance from the FAQ
    When the user asks an unvetted medical question: "Can I take PrEP with blood pressure medication?"
    Then the pet persona humbly responds: "I don't know that one yet. Let's check with a doctor or clinic."
    And the pet provides a direct shortcut to the clinic directory

  Scenario: Disabled inference replaces only the Pet Chat tab with searchable FAQs
    Given the device's resolved inference backend is disabled
    When the user opens "Gaâmtachi's room"
    Then the feature tab is labeled "Chat"
    When the user opens Chat
    Then the companion Chat screen shows the "FAQs" and "AI Advisor" tabs
    And reviewed questions and answers appear in the app language within the companion screen
    And FAQ questions begin collapsed
    And a search textbox is available
    When the user searches for "missed days"
    Then a matching reviewed question is shown
    When the user expands that question
    Then its answer is displayed
    When the user selects "AI Advisor"
    Then the AI Advisor screen opens
    When the user returns to Chat
    Then the FAQs tab and its content are still available
    And no model verification, download, or loading is started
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
    And the required model files and knowledge bundle are present on-device for this offline run
    And Chat setup is deferred until an eligible user opens Chat from the Room feature tab
    And opening Chat verifies the knowledge bundle and loads provisioned models or provisions missing models before enabling conversation
    And the device is operating completely offline with airplane mode enabled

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
@critical @privacy @cloud_advisor @decision1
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

To execute these BDD specifications within Flutter integration tests, the following test harness components will be implemented in `flutter/integration_test/test_harness/`.

### 3.1 Gherkin Step Definition Mapping Architecture

```
┌────────────────────────────────────────────────────────┐
│               GHERKIN FEATURE SPECIFICATION            │
│  "When the simulated clock advances to 23:45..."      │
└───────────────────────────┬────────────────────────────┘
                            │
                            ▼
┌────────────────────────────────────────────────────────┐
│                  STEP DEFINITION BRIDGE                │
│  timeMachine.travelTo(tester, DateTime(2026, 10, 23))  │
└───────────────────────────┬────────────────────────────┘
                            │
            ┌───────────────┴───────────────┐
            ▼                               ▼
┌───────────────────────────┐   ┌────────────────────────┐
│     UI LAYER ASSERTION    │   │  EVENT AUDIT ASSERTION │
│ expect(find.text(...))    │   │ expectEventLogMatches()│
└───────────────────────────┘   └────────────────────────┘
```

### 3.2 Time-Machine Harness (`time_machine.dart`)
```dart
class TimeMachine {
  TimeMachine(this.store, DateTime start) : _current = start {
    store.timeMachineOverride(_current);
  }

  final AppStore store;
  DateTime _current;

  DateTime get now => _current;

  Future<void> advanceToTime(WidgetTester tester, int hour, int minute) async {
    var target = DateTime(_current.year, _current.month, _current.day, hour, minute);
    if (!target.isAfter(_current)) {
      target = target.add(const Duration(days: 1));
    }
    await travelTo(tester, target);
  }

  Future<void> advanceBy(WidgetTester tester, Duration duration) async {
    await travelTo(tester, _current.add(duration));
  }

  Future<void> travelTo(WidgetTester tester, DateTime target) async {
    _current = target;
    store.timeMachineOverride(_current);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
  }
}
```

### 3.3 Event Ledger Assertion Harness (`event_auditor.dart`)
```dart
class EventAuditor {
  EventAuditor(this.store);
  final AppStore store;

  void assertEventLogged(EventType type, {Map<String, dynamic>? payloadMatch}) {
    final matches = store.log.where((e) => e.type == type && !store.isEventRemoved(e.id));
    expect(matches, isNotEmpty, reason: 'Expected event of type $type not found in ledger');
    
    if (payloadMatch != null) {
      final found = matches.any((e) {
        for (final entry in payloadMatch.entries) {
          if (e.get(entry.key) != entry.value) return false;
        }
        return true;
      });
      expect(found, isTrue, reason: 'Event $type found but payload did not match $payloadMatch');
    }
  }

  void assertNoDuplicateSlots() {
    final slotSet = <String>{};
    for (final event in store.log) {
      if (event.type == EventType.doseTaken) {
        final slot = event.get<String>('slot');
        if (slot != null) {
          expect(slotSet.contains(slot), isFalse, reason: 'Duplicate dose event for slot $slot');
          slotSet.add(slot);
        }
      }
    }
  }
}
```

---

## 4. BDD Traceability & Quality Gate Matrix

| BDD Feature ID | Product Spec Section | Critical Quality Gate | Automated Test File |
| :--- | :--- | :--- | :--- |
| **Feature 1: Daily Oral** | Spec §3, §4 | Gate 1 (Clinical Timings) | `journeys/daily_oral_journey_test.dart` |
| **Feature 2: Shame-Free Recovery** | Spec §5 (Game Layer) | Gate 1 (Non-punitive Invariants)| `journeys/shame_free_journey_test.dart` |
| **Feature 3: 2-1-1 MSM Missions** | Spec §3, §5 | Gate 1 (MSM Guidelines & Caps) | `journeys/mission_211_journey_test.dart` |
| **Feature 4: Emergency PEP Escalation**| Spec §10 (Red Flags) | Gate 4 (Zero-LLM Crisis Escalation)| `journeys/emergency_pep_journey_test.dart` |
| **Feature 5: Camouflage & Duress** | Spec §6 (Privacy) | Gate 2 (Anti-Disclosure & Sealing)| `journeys/camouflage_duress_journey_test.dart` |
| **Feature 6: Regimen Switch** | Spec §3, §4 | Gate 1 (Preserved Rulings) | `journeys/regimen_switch_journey_test.dart` |
| **Feature 7: Emotional Memory** | Spec §9 (Reflective Memory)| Gate 4 (Unprompted Topic Exclusion)| `journeys/emotional_memory_journey_test.dart`|
| **Feature 8: Encrypted Backup** | Spec §7, §12 (PDPL 2026) | Gate 5 (Deterministic Replay) | `journeys/backup_recovery_journey_test.dart` |
| **Feature 9: Pet Care & Mechanics** | Spec §5, §6 (Privacy & Game) | Gate 1, Gate 2 (Visuals, Tone, Filter) | `flutter/integration_test/app_e2e_test.dart` (Chat/FAQ entry), `journeys/pet_mechanics_journey_test.dart` |
| **Feature 10: On-Device Edge AI** | Spec §11 (Edge AI RAG) | Gate 6 (Zero-Hallucination & SLAs) | `integration_test/edge_advisor_e2e_test.dart` |
| **Feature 11: Home-Screen Widget** | Spec §6 (Privacy), §13 (Widget) | Gate 2 (Privacy Boundary & Mood Mapping) | `integration_test/journeys/widget_journey_test.dart` |
| **Feature 12: Cloud Advisor Router** | Spec §11 (Cloud AI Advisor) | Gate 2, Gate 4 (Consent, privacy, fail-closed routing) | `backend-go/internal/httpapi/server_test.go`, `flutter/test/advisor_test.dart`, `flutter/test/advisor_stream_test.dart` |

---

## 5. Continuous Integration Execution Strategy

1. **Pre-Submit PR Gate (Lightweight BDD Smoke):**
   - Runs `daily_oral_journey_test.dart` (Days 1–7) + `emergency_pep_journey_test.dart`.
   - Ensures no PR breaks baseline daily adherence or emergency PEP routing.
   - Target execution time: `< 90 seconds`.

2. **Nightly Full BDD Suite:**
   - Runs all 12 Features across complete time-travel permutations.
   - Runs in dual locales (`en` and `vi`).
   - Asserts zero unhandled exceptions, zero leaky notification strings, and strict SQLCipher event consistency.
