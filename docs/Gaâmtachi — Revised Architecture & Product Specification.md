# Gaâmtachi — Revised Architecture & Product Specification

Oct 16, 2026 · @Kien Le

## Summary and scope

Gaâmtachi is a non-profit pet companion that helps people on PrEP take their doses on time, built in Flutter for iOS and Android, in Vietnamese and English.

A virtual pet reflects the user's adherence. A clinical engine, kept separate from the game, decides what counts as on time. AI features make the app warmer and easier to use, but every one of them has a non-AI fallback, so the app stays safe when a model is wrong or a phone is too weak.

**Scope of the first release.** Everything described here ships in v1, on both platforms. Each AI feature sits behind a feature flag and passes its own quality gate (section 14). A feature that misses its gate ships switched off.

**What changed from the original specification**

- Clinical rules now live in versioned configuration, apart from pet moods and rewards.
- The pet no longer leaves when a dose is missed. It waits, and nothing the user earned is taken away.
- The app supports three regimens: daily, event-driven 2-1-1 and injectables.
- Optional Google or Apple sign-in, a backup key held only by the person, and silent encrypted backup into their own cloud are added.
- AI runs as a cascade, with deterministic paths first and cloud last. The pet speaks from written phrases when no local model runs.
- Playdates are deferred. The cloud Advisor is consent-based and goes through a gateway we control.
- The legal basis is updated to Vietnam's 2026 personal data law (section 12).

## Principles and non-goals

The app is a helper that comforts and points people to real help. It is not a symptom lookup and it does not play doctor.

**Principles**

- Honesty is never the worst choice. Logging a skipped dose costs no more than silently missing it.
- A sad pet costs the user nothing already earned. Coins never go negative.
- Nothing that affects health logic can be bought, and the app has no purchases. It is a non-profit.
- Models propose; rules and the user decide. Every write from natural language passes a confirmation card.
- Privacy defaults protect first against casual disclosure: a partner, relative, roommate or coworker.
- Every AI feature has a working non-AI fallback.

**Non-goals**

- Diagnosing, prescribing, or suggesting a change of regimen.
- Replacing clinicians. Human clinician access is a later addition.
- A public playdates network in v1.
- Rewards with real-world value, which would make self-reported logs worth faking.

## Regimens and clinical configuration

The app supports three regimens, and every timing rule lives in a versioned configuration file that a clinician signs off on, never in code or in the pet logic.

| Regimen | Who | Rule | Status in Vietnam |
| --- | --- | --- | --- |
| Daily oral | Anyone prescribed daily PrEP | One dose per 24-hour slot | Generic TDF/FTC approved since 2019 ([PrEPWatch](https://www.prepwatch.org/countries/vietnam/)) |
| Event-driven 2-1-1 | Men who have sex with men only | Two pills 2–24 hours before exposure, one 24 hours after the first dose, one 24 hours after that. If exposure continues, one daily until two doses after the last exposure | In the revised national guidelines for MSM ([Viet Nam News, 2020](https://vietnamnews.vn/society/804240/pre-exposure-prophylaxis-enrollment-surges.html)) |
| Injectable | Clinic-administered | Cabotegravir: two injections a month apart, then every two months. Lenacapavir: initial injection plus oral doses on days 1 and 2, then every six months | Cabotegravir listed as approved in 2026, though the entry was hard to read. Lenacapavir under review |

The injectable schedules above come from memory and are unverified. The 2-1-1 wording needs checking against the current national guideline text. Lenacapavir stays behind a feature flag until it is approved.

**Configuration rules**

- Each entry carries its source, date and reviewer. Windows, grace periods, schedules and advisory triggers are all configuration.
- The game layer reads the configuration and can never change it.
- Every derived result is stamped with the configuration version, so past rulings can be reproduced.
- Pet mood thresholds are separate from clinical windows (section 5).

**Review gate.** Before launch, a clinician reviews the configuration, the FAQ, the red-flag cards, the 2-1-1 eligibility gating and the sympathy-prompt wording. We record what was reviewed, which version and when. A second reviewer with HIV or PrEP experience is added later. The reviewer's name is not used as an endorsement without their agreement.

**Context.** PrEP is not covered by national health insurance, and about 90% of its funding has come from donors ([PrEPWatch rollout report, June 2025](https://www.prepwatch.org/wp-content/uploads/2025/06/GettingRolloutRight_Vietnam_June2025.pdf)). The app therefore never assumes a clinic supplies the pills.

## Core domain model

The app's truth is an append-only event log. Streaks, coins, moods and summaries are recomputed from it and never stored as facts.

**Events.** Each event has a time-ordered unique ID, a type, a payload, a schema version, the time it happened with its timezone, the time it was recorded, and how it was entered (tap, text or voice). Types include dose taken, dose skipped, exposure logged, supply updated, HIV test done, clinic visit, regimen changed, purchase and setting changed. Edits are new events that point at the one they replace. Each event is tagged clinical, game or journal, so sharing can later be selective.

**Storage.** Encrypted SQLite (SQLCipher) replaces Hive and Isar from the original specification. It suits an event log and queries, and Isar is poorly maintained. The shipped FAQ index is a plain read-only file.

**Daily slots.** Each day has one slot that opens at the scheduled time and closes when the next slot opens.

| State | Enters when | Leaves when |
| --- | --- | --- |
| Upcoming | The slot has not opened yet | The scheduled time arrives |
| Due | The slot is open and no dose is logged | A dose is logged, or the next slot opens |
| Taken on time | A dose is logged within the on-time window | Final |
| Taken late | A dose is logged later in the slot | Final |
| Skipped | The user logs "didn't take it" with a reason | Final |
| Missed | The slot closed with nothing logged | Final |

Skipped and Missed are identical for streaks and coins. Only the pet's response differs.

**2-1-1 missions.** A mission is one planned exposure and its required doses. Any gap routes to advice and never to improvisation.

&#91;embedded content: 2-1-1 mission states · 5 states, 1 advice exit\]

Missions run left to right, and the advice card catches all three gaps.

Follow-up doses fall 24 and 48 hours after the pre-dose. Logging further exposure days pushes the last required dose back, until two doses have passed after the last exposure. The mission needs advice in three cases: exposure logged before the pre-dose, a pre-dose taken under 2 hours before exposure, and a missed follow-up dose. The advice card is the clinic or PEP card, and PEP works best within 72 hours.

**Injectables.** The app keeps a calendar of due dates with reminders and an overdue advisory. The injection itself happens at a clinic.

**Time.** Instants are stored in absolute time with the timezone name. Schedules follow the user's local clock, and the 24- and 48-hour 2-1-1 intervals are computed in absolute time. The rule for travel across timezones is still open (section 15).

**Supply and health tasks.** The app forecasts supply from logged doses and reminds the user when about a week remains. It also reminds about an HIV test roughly every three months. Clinic visits are logged by the user. All three earn small reward bonuses.

**Switching regimens.** Users can switch at any time, and we do not gate it on a clinician, because blocking would push people to quit or log inaccurately. At the switch, the app shows the guideline text for that transition once it has been sourced. The streak pauses and does not reset. Any overdue slot is judged under the old regimen, so a switch cannot erase a miss. Users can correct their regimen without penalty in the first few days. A "paused" state is set by the user, and the app asks gently after a long gap with no logs.

## Game layer

The game layer rewards taking doses and never punishes a mistake. It reads the event log and cannot alter any clinical result.

**Streak rules.** The thresholds below are game parameters, not clinical ones, and they are starting values to tune.

| Dose outcome | Streak effect |
| --- | --- |
| On time (within about 2 hours) | Streak continues, full coins |
| Mildly late (up to about 6 hours) | Streak continues, fewer coins |
| Moderately late (up to about 12 hours) | Uses a freeze. Breaks the streak if none is left |
| Very late or missed | Breaks the streak, even if a freeze is available |

Users get about two freezes a month, plus one earned at streak milestones. A broken streak affects only the game. The "doses in the last 7 days" figure is unaffected. 2-1-1 users get a "missions completed correctly" streak instead of a daily one.

**Journey.** A second, never-resetting track counts total days cared for. The pet grows through stages on this count, with milestones such as "100 days together". A broken streak never undoes growth. This is the main protection against a guilt spiral.

**Earning.** Taking doses is the main source of coins. Honest skips with a reason earn a small amount. Health tasks (HIV test, refill before running out, clinic or injection visit) earn small bonuses. A daily mood check-in and short learning cards earn small capped amounts. Optional steps, sleep and mindfulness data add capped bonuses. People without a wearable are never disadvantaged. 2-1-1 rewards are for completing a mission correctly and are capped monthly, so the app never pays for more exposure events.

**Spending.** Everything is cosmetic or expressive: outfits, rooms, toys, voices and phrase packs. Privacy tools such as alternate app icons stay free. There are no purchases, no limited-time offers and no real-world prizes.

**Pet mood and intensity.** The pet reacts in three tiers by lateness, as in the original specification, with one change: the third tier is a waiting pet, not a pet that leaves.

| Lateness | Pet state |
| --- | --- |
| Under 1 hour | Happy |
| 1 to 4 hours | Anxious, with a thought bubble asking if the dose was taken |
| 4 hours or more | Waiting, with a small bag, easy to cheer up with one log |

Every sad state offers one-tap actions: log it now, or tell the pet why it was skipped. The message matches the clinical reality. A daily dose a few hours late still counts, and the text says so. Users choose a pet intensity of gentle, standard or strict. The default is open (section 15).

**Data.** Coins, levels and the journey are replayed from the event log, so they stay consistent across devices.

## Privacy and camouflage

The app is designed so that nobody who glances at the phone, or picks it up, can learn the user is on PrEP. The threat is a partner, relative, roommate or coworker, not forensic analysis.

| Surface | Risk | Default |
| --- | --- | --- |
| App name and icon | Visible on the home screen and in purchase history | Neutral pet-game name from day one. To our knowledge iOS alternate icons change the icon but not the displayed name, so we do not rely on renaming. No PrEP or HIV wording in the store listing, subtitle or screenshots |
| Notifications | Lock-screen text and sound | Neutral wording, editable by the user ("Time to feed your pet"). Local notifications, so no server push carries text. Pet sounds and voice off |
| Home-screen widget | A sad pet reveals adherence | Off by default. If on, it shows a generic pet and never the adherence mood |
| App-switcher preview | The snapshot shows medical screens | Blur on backgrounding. On Android, block screenshots on health screens |
| Reopening the app | Someone grabs the phone | Auto-camouflage whenever the app is backgrounded or idle briefly |
| Biometrics and passcode | A partner may use the user's face or know the device passcode | A separate app PIN, not only Face ID. An optional duress PIN opens pet-only mode |
| Keyboard | Autocomplete learns journal words | Personalized learning disabled on text fields |
| System traces | Apple Health, calendar, Spotlight, Siri suggestions | Never write medication data to Apple Health or the calendar. Keep the app out of system search |
| Device backups | Backups copy local data | Encrypted database with the key excluded from device backups. The account backup is the restore path |
| Network | Server names visible to routers and ISPs | Neutral domain names, with no PrEP words |
| Account email | Reveals the account | Aliases allowed, and no marketing email |

**Camouflage mode.** Pet-only mode replaces the original specification's separate 2D mini-game. The app is genuinely a pet game, and camouflage hides the health layer, leaving a normal pet-care game. The mask gesture (double-tap the pet's head or shake) stays as an option, but auto-camouflage on backgrounding is the main protection, because shake and double-tap can fire by accident and are guessable.

**2-1-1 screen.** The original specification's high-visibility interface conflicts with camouflage. It becomes a high-contrast style inside the protected area, not a loud screen.

**Voice.** Voice logging and a talking pet can leak in public, so voice is off by default.

**Trade-off.** Hidden reminders are easier to miss. Users choose their own visibility level, with the trade-off explained, and the pet nudges them toward a reminder style that works.

## Accounts, backup and sync

Signing in with Google or Apple is optional. Progress is backed up automatically into the person's own Google Drive or iCloud, encrypted with a backup key only they hold, so signing in on a new phone and entering the key restores everything.

**Accounts.** No real name, phone number or password. Sign-in uses Google or Apple; the backend exchanges the ID token once for an opaque session token and keeps only an irreversible subject hash, never a name or email. Signing in is the user's opt-in to backup and to the Advisor, and the welcome screen explains it in plain language. Nothing is pre-ticked.

**Keys.** The app makes a random 32-byte backup key on the phone. It never leaves the phone and is shown once as a written-down key with a check code. Android Block Store can carry it to a new phone on the same account. Backups are encrypted in chunks with it and stored in Google Drive's app data folder or in iCloud (CloudKit). Because our servers never hold the backup, a server breach cannot expose it.

**Accepted risk.** Losing both the backup key and the phone means the backup is lost, because nobody can decrypt it, including us. The key screen says so in one plain sentence. An optional recovery phrase can be added later without redesign.

**Silent backup.**

- Only the event log is backed up. It is tiny, so cellular data and storage do not matter.
- No prompts and no notifications. The app uploads after changes and on backgrounding, with a randomized delay of up to a few hours, so the server cannot read dose times from upload timing.
- Changes queue offline and retry. Each chunk is authenticated and chained to the previous one, so a server that withholds or reorders data is detected.
- Silent does not mean hidden. Settings shows a quiet "last backed up" status, a switch to turn backup off and a way to delete it. If no backup succeeds for several days, the app warns inside the app, never by push.

**Restore.** Log in, download, decrypt, replay the events and rebuild streaks, coins and mood. If the phone already holds local data, the two sets merge by event ID, with the rule of one dose per slot: keep the earliest and ignore duplicates. After a restore the app re-creates local reminders, asks for notification and health-data permissions again, and re-downloads the models.

**Devices.** A second phone can restore safely because events merge. A “Use this phone” notice shows that only one phone writes the backup at a time. Logging out keeps the encrypted local data on the phone, so a user who never backed up can still restore the latest local snapshot by signing in again, and the app merges it with the cloud backup by event ID. Erasing local data is a separate, deliberate choice, and the app PIN still protects whatever stays on the phone. There is no device list: reminders are local to each phone, and a lost phone stays protected by its app PIN.

**What the server sees.** For backup, nothing: it lives in the person's own cloud. For the Advisor, an anonymous subject hash and a monthly question count. IP addresses and question text are not logged.

| Tier | What it is | Server can read it |
| --- | --- | --- |
| 1. Encrypted backup | Event log, restored after sign-in and key entry | No |
| 2. AI Advisor memory | Structured summaries made on the phone, stored separately | Yes, by design, only after consent |
| 3. Clinic sharing (future) | A snapshot package wrapped to the clinic's public key | Only the clinic |

**Consent ledger.** The phone and the server record what the user agreed to: wording version, scope and time. Revoking consent deletes everything derived from it, and the user can read an audit log.

**Deletion.** Deleting the account removes the encrypted backups, the Advisor memory and the consent records, except what the law requires us to keep.

## Local AI

The local models are modest, so the app treats them as proposers inside a cascade where deterministic paths come first, and a message is handled by the first layer that can answer it. The roster below comes from the published model cards; the exact figures are the cards' own.

| Model | Job | What the card says |
| --- | --- | --- |
| [GLiNER2.5-multi-Decide](https://hf.co/fastino/GLiNER2.5-multi-Decide) (287M, Apache 2.0) | Intent, mood and red-flag labels in one pass | 56.7% average exact match on an English, non-medical benchmark. The English-only [GLiNER2.5-Decide](https://hf.co/fastino/GLiNER2.5-Decide) (340M) scores 60.2%. Not a general model: it does not reason or answer open questions. Python install only, with no mobile build |
| [Qwen3.5-0.8B](https://hf.co/Qwen/Qwen3.5-0.8B) (Apache 2.0) | Pet voice and light rephrasing | Intended for prototyping and fine-tuning. Instruction following 52.1 (IFEval, non-thinking), knowledge 29.7 (MMLU-Pro), multilingual 34.1 (MMMLU). Community GGUF, MLX 4-bit and ONNX builds exist |
| [BGE-M3](https://hf.co/BAAI/bge-m3) (MIT) | Embeddings for retrieval and red-flag matching | 1024 dimensions, 8192-token input, 100+ languages, dense, sparse and multi-vector modes. ONNX weights published. About 568M parameters from memory, which the card does not state |
| Platform speech recognition and voices | Voice in and out | First choice over a bundled model, to save memory. Vietnamese quality to be tested |

We use the multilingual GLiNER model for Vietnamese, to be fine-tuned later on our own Vietnamese and red-flag data. Gemini Nano and Apple's on-device model are optional replacements for Qwen on flagship phones, and stay off until tested.

&#91;embedded content: AI cascade · 5 layers, each with its own outcome\]

A message falls down the left column until a layer handles it, and the right column shows what the user gets.

**Confidence.** The scores are not probabilities and must be calibrated on our own test set. Each decision has three zones: high confidence acts (writes still pass a confirmation card), medium asks with quick-reply chips, and low says "not sure" or offers the cloud Advisor with consent.

**Resources.**

- One model is loaded at a time and unloaded when idle. GLiNER is the smallest and most used, so it stays warm. BGE-M3 and Qwen load on demand.
- Full mode has all models available. Saver mode skips generation and uses written phrases, rules and retrieval. Minimal mode keeps reminders and logging only.
- The app watches the operating system's low-power and thermal signals and drops a mode before the phone throttles. Batch jobs, such as journal extraction, run while charging.
- Models are downloaded on Wi-Fi after onboarding, with version checks and rollback, and not bundled in the app. If a model fails to load, the app falls back one layer.

**Privacy.** Message content is never logged. With consent, beta builds log only scores and outcomes, so thresholds can be tuned without reading private messages.

## Pet voice and retrieval answers

The pet answers questions in a child-like voice, but every fact it states comes from vetted text, so comfort never costs accuracy.

**Flow.**

1. The red-flag check runs first. A hit shows the fixed card, and the pet only shows sympathy.
2. BGE-M3 embeds the question and searches the shipped FAQ index. The FAQ is small and covers common worries, such as a missed dose or early side effects, not a medical encyclopedia.
3. If similarity is below the threshold, the pet says "I don't know that one yet" and offers the AI Advisor.
4. Otherwise Qwen writes the reply in the pet's persona, using the retrieved passage and the user's mood from GLiNER.
5. A verifier checks that every number, drug name, time span and negation in the reply appears in the source. If the check fails, the pet shows an intro phrase and the passage as written.
6. The reply shows a short pet bubble plus a small source card with the original passage one tap away. Every answer ends by pointing to real help.

**Two ways to generate the reply (decision open).**

- **Pinned facts, recommended.** Each FAQ entry has a hand-written, simple pet-safe summary beside its authoritative text. Qwen writes only the comfort and framing, and the fact line is inserted unchanged. The child feeling comes from the framing and plain wording, and the facts cannot drift.
- **Full paraphrase.** Qwen restates the passage in its own words. It sounds more natural but depends on the verifier, and a 0.8B model's Vietnamese is unproven.

**Scope.** The pet answers only from entries tagged safe for it. Anything else gets the "I don't know yet" response, which also suits the persona.

**Fallbacks.** In Saver mode, or when a model is missing, the pet uses the authored summary with a written intro phrase. Running both models means swapping them in sequence, which adds seconds on mid-range phones. Cache embeddings for common questions, or use a smaller embedding model so both can stay loaded.

**Pet memory.** The pet remembers the user through small label records, never raw words. The design adapts the first half of Reflective Memory Management ([Tan et al., ACL 2025](https://arxiv.org/abs/2503.08026)), which summarizes each session into topic memories and merges them with existing ones. It drops the second half, a reranker trained by reinforcement learning from the model's own citations, because that needs a model that cites reliably and training on each phone. Nicknames, favorites and how the user wants to be addressed in Vietnamese are memory records too, because pronouns carry so much of the tone. Everything stays on the phone and in the user's encrypted backup. Nothing goes to the Advisor unless the user shares it as a structured summary.

**Writing.** At the end of a check-in or chat, the labels GLiNER extracted become a candidate record. BGE-M3 finds the nearest existing record. A close match is merged (count up, last-seen date updated, strength refreshed) and anything else is added as new. No language model makes this decision, because a 0.8B model is unreliable at it. Each write is an event in the log, so memory is backed up, restored and merged like everything else.

**Record.** Topic label, kind (upcoming event, resolved, interest, worry, preference), feeling, first and last seen, count, strength, a sensitive flag, and whether the user confirmed it. An upcoming event, such as a clinic visit taken from the calendar, carries a follow-up date.

**Recall.** When the user opens the pet or starts a check-in, records are scored by relevance to the current labels, recency, strength and user confirmation. The top three feed the phrase library, optionally warmed by Qwen. Three is a starting value. The paper retrieves twenty and keeps five, but those are paragraphs and ours are short labels.

**What the pet may bring up unprompted.** Only positive, neutral or resolved records and upcoming events. Sensitive records (stigma, partner, sexual health, fear of being found out) are never named unless the user raises them first. A past side effect that went away is celebrated ("Bụng bạn hết đau rồi, giỏi quá!"), and a past worry is not mentioned.

**Forgetting.** Strength fades over weeks unless the record is refreshed, and sensitive records fade faster. The rates are starting values to tune.

**User control.** A "What Gaâm remembers" screen, behind the app PIN, lists every record and lets the user delete any of them. Each recall carries a small "not right" button that lowers the record's strength and flags it for removal. Memory never appears in notifications or widgets. A wrong memory is worse than none, so the Vietnamese evaluation set includes a wrong-recall test.

**Learning what helps.** After the first release, taps on "that helped" can adjust record weights by kind. This is the light version of the paper's reinforcement idea, with no model training on the phone.

**Character.** Positive but understanding, cute and innocent. The pet acknowledges the feeling first, then adds one encouraging line. When a dose is late the pet is sad in its animation and in one short line, and never blames. It knows a lot about the user, from memory and dose history, and about PrEP, from the vetted FAQ. Outside that it says it doesn't know and points to the doctor, and it never claims to know everything.

**Voice.** Speech recognition uses the platform's on-device recognizer first, with audio never leaving the phone, and only the transcript enters the pipeline. Red-flag detection runs over several candidate transcripts, not only the top one, because mistaken tones can hide the key words. Text to speech uses system voices and is off by default.

## Safety and red flags

Red-flag detection leans toward recall: it asks a gentle question too often rather than miss someone who needs help, and it never relies on understanding Vietnamese tones alone.

**Detectors.** Three signals, and any one can trigger the check:

- **BGE-M3 matching.** The message is compared with a curated set of example red-flag sentences, so paraphrases still match. The set also holds benign look-alikes, such as a headache after studying, and the gap between the closest red-flag and closest benign example is part of the score.
- **GLiNER labels.** Red-flag labels with descriptions, to be fine-tuned later on our own Vietnamese data.
- **Language-free paths.** A permanent "Something happened / I need help" button, quick-pick situation chips, and structured triggers from app data such as several missed doses in a row. These need no language understanding and count as full confidence.

The original idea of a keyword lexicon was dropped. Because embeddings can miss blunt, very short phrases, we test those explicitly, and if they are missed we add back a small fixed list.

**Measuring confidence.** Neither model's score is a probability.

- Each category gets two thresholds, chosen on a labeled test set. The low one triggers the sympathy prompt, and the high one shows the help card directly.
- The low threshold is chosen for a recall target (we propose 95% or higher) and an annoyance budget (about one false prompt per 20 normal messages). Both are proposals to confirm.
- The prompt fires if either detector crosses the low threshold. The hard card needs one very high score or both detectors agreeing.
- At the start we use conservative thresholds and accept more prompts, then tighten as the test set grows.
- If a user keeps answering "no, just chatting", medium prompts can pause briefly, but the high-confidence card never does.
- Voice transcripts carry the recognizer's own confidence, and low confidence counts as uncertain.

**The sympathy prompt.** The pet says something like "Oh no, are you okay?" with three buttons: yes, something happened; no, just chatting; not sure. Yes or not sure opens category chips, pre-selected if the detector had a guess, so nobody retypes the details.

**Categories and cards.** Possible exposure (PEP within 72 hours), warning symptoms, crisis or self-harm, allergic reaction, and coercion or abuse. Each card is fixed, reviewed text with a comforting line from the pet, one clear next step with its time window if it matters, and a button to call or open the hotline or clinic list. The hotline list is supplied by the product owner. An optional "I'll check on you tomorrow" reminder uses neutral wording. The card does not analyze symptoms or list possible causes.

**Mood check-ins.** A check-in that comforts, builds a private picture of how the user is doing, and catches distress without feeling like a questionnaire. The flow:

1. The check-in starts when the user chooses to interact with the pet, and the pet then asks how they are. There is no push notification, which could reveal the app.
2. Input is one tap on five faces, with an optional "tell me more" by text or voice. Tap-only works with no AI and is the fallback.
3. Free text goes through the red-flag detectors first. A hit shows the sympathy prompt or help card and skips mood analysis.
4. GLiNER labels the mood (calm, tired, anxious, sad, angry, ashamed, lonely, happy) and any themes (side effects, fear of being found out, relationship, work, sleep, dose worry).
5. The pet replies with a short written phrase chosen by mood, theme and intensity setting, optionally warmed by Qwen. It validates the feeling and gives at most one gentle suggestion.
6. After five low-mood days out of seven (the agreed starting value, to tune with real data), the pet gently suggests talking to someone and shows the support resources. It never labels the user.
7. Only the mood label and themes are saved, and the typed or spoken words are discarded once labeled. The pet's memory is built from these labels alone (section 9). A "keep this in my journal" button is an opt-in for the user's own reading and is never used as pet memory. Everything stays on the phone unless the user shares it with the Advisor.
8. A small, capped coin is earned for checking in, never for answering "happy".

A model never writes the response to anything about self-harm. That always gets the fixed card.

**Honest limits.** The app never says "I checked and you're fine". The pet can say it is a little pet who may not understand everything, and the help button stays visible. Red-flag detection works offline, so the cloud Advisor is never the only safeguard.

## Cloud AI Advisor

The AI Advisor is an optional, consent-based cloud assistant for questions the local layers cannot answer, and it is always labeled as AI. Until funds or volunteers allow human clinicians, it is the only "clinic" the app offers, so we call it an advisor and never a clinic.

**Role.** Education and adherence support, not diagnosis or prescribing. Telemedicine and medical-advice rules in Vietnam may apply to individual advice, and a lawyer must confirm where that line sits (section 12).

**Gateway.** The app never calls an AI vendor directly. It talks to a thin Go backend we control (Go, Postgres, Qdrant, Genkit), which:

- checks the user's consent tier and refuses anything not consented to;
- strips identifiers before anything leaves our servers;
- keeps vendor keys off the phone and lets us switch or combine vendors without an app update;
- logs events and errors, never message text.

**Minimization.** The Advisor receives structured summaries, such as "took 6 of 7 doses, 2 late, 9 days of supply left", and not the dose log or journal. Journal text is never sent unless the user turns that on. On the phone, a local model first removes names, places and similar details from any free text. A multilingual PII model from the same publisher as GLiNER exists, and we have not yet read its card.

**Memory.** Server-side memory is small and structured. A "what the Advisor remembers about me" screen lets users read, edit and delete entries. It is encrypted at rest, kept separate from backups, and deleted on withdrawal of consent. Stored memory is hosted in Vietnam if feasible, which the lawyer must confirm.

**Safety rules around the model.**

- Answers are grounded in versioned, cited guideline content, not the model's memory.
- It never changes or suggests changing a regimen.
- Suspected exposure routes to PEP within 72 hours, symptoms route to care, and a mental-health crisis routes to crisis support.
- A fixed set of tricky cases (dosing, interactions, crisis messages) is tested before launch.
- A "flag for human review" button shares only that conversation, with consent, so volunteers or clinicians can plug in later.

**Vendor.** Open between Claude and GPT. Run the same Vietnamese PrEP question set through each candidate and compare accuracy, tone, retention terms and regional options. To our recollection both vendors do not train on API data by default and offer stricter retention terms to some customers. We have not verified this, and terms change, so check the current versions.

**Cost.** The Advisor is the main running cost for a non-profit. It is rate-limited per user with a monthly cap, answers common questions from a cache, and can fall back to a cheaper model. The cap numbers are open (section 15).

## Legal and compliance

Vietnam's Personal Data Protection Law has applied since 1 January 2026, and Decree 13/2023 stopped applying the same day, so the original specification's legal basis is out of date. This section is a checklist for a Vietnamese privacy lawyer, not legal advice, and it was last checked on 16 October 2026.

**What we found** ([Tilleke & Gibbins](https://www.tilleke.com/insights/new-decree-provides-guidance-for-vietnams-personal-data-protection-law)):

- The law was issued in June 2025, and Decree 356/2025/ND-CP, promulgated on 31 December 2025, details and guides it.
- Default consent and ambiguous opt-in wording are barred. Consent must be clear.
- Data processing and data transfer impact assessments have mandatory templates. The five-year grace period for small enterprises and startups does not apply to anyone who directly processes sensitive data, which describes this app.
- Transfer agreements must cover specified content, including the legal basis, protection duties and data subject rights.
- Under the old decree, health data was sensitive and the processor bore the burden of proof for consent ([Duane Morris](https://blogs.duanemorris.com/vietnam/2023/11/30/new-decree-on-personal-data-protection-and-cross-border-provision-of-data-the-basics-and-guidance-on-practical-handling/)). We could not confirm how the new law treats health data specifically.

**What the design already provides.** Explicit, unbundled consent at signup and for each sharing tier. A consent ledger. Real deletion. A readable audit log. End-to-end encrypted backup. Minimization before any cloud call.

**For the lawyer to confirm.**

1. How the law treats health data, and whether encrypted backups still count as personal data.
2. The impact assessment and transfer assessment we must file, and when.
3. Whether stored Advisor memory must stay in Vietnam, and what the AI vendor transfer requires.
4. Which legal entity is the data controller for a non-profit with no company yet.
5. Whether an AI advisor giving individual guidance counts as medical advice or telemedicine.
6. Wording rules for the app-store listings and in-app disclaimers.
7. Retention periods the law requires us to keep after account deletion.

## Corrections to the original specification

The original specification had fifteen problems, and each is resolved in this document or listed as open work.

| Area | Problem in the original | Correction |
| --- | --- | --- |
| Hardware tiers | The flowchart sends devices under 17 TOPS to cloud, but the matrix and code use 11 | One source of truth in configuration, tuned on measured speed and not only a TOPS table |
| Elite tier | The matrix says 8 GB or more, but the code checks only TOPS. It is never wired to Gemini Nano or Apple's model, and `runGlinerDecide` has no native implementation | Elite tier stays optional until tested. The native GLiNER bridge is real work (section 8) |
| Memory | The 750 MB claim leaves out BGE-M3 | One model loaded at a time, with the budget measured |
| Cloud tier privacy | Low-end phones send pet conversations to the cloud, contradicting the privacy promise, and `parseInputIntent` returns a hardcoded "casual\_chat" there | The pet uses a written phrase library with no cloud call. Detection falls back to language-free paths |
| iOS code | `controller.controller.binaryMessenger` | `controller.binaryMessenger` |
| Android code | `activityManager.getMemory(...)` | `getMemoryInfo(...)` |
| Android chipsets | Codename mapping looks wrong: `kalama` is Snapdragon 8 Gen 2, and 8 Gen 3 is `pineapple` (from memory, unverified). String matching on hardware names is brittle | Probe capability and measure speed on first run |
| iPhone mapping | Lists only Pro models, so base iPhone 13, 14 and 15 count as 0 TOPS and go to cloud | Map by chip and RAM, not Pro-only identifiers |
| Missed-dose state | The pet packs and leaves, and "breached" at 4 hours is stricter than daily PrEP needs | A waiting pet, with pet thresholds separate from clinical windows |
| 2-1-1 | Omits the 2–24 hour pre-dose window and the MSM-only limit | Both added (section 3) |
| Storage | Hive or Isar, with no key management | SQLCipher, with a device-only key |
| Playdates | Needs a server and message moderation, against the offline-first promise | Deferred. Later version uses fixed message cards, not free text |
| Widget | iOS only, and a sad pet reveals adherence | Android added later, and off by default |
| Legal basis | Decree 13/2023 | Personal Data Protection Law 2026 (section 12) |
| Naming | Gaâmtachi in the text, `gametchi` in the channel and package | One name everywhere |

The model names in the original were checked against Hugging Face. GLiNER2.5-Decide, Qwen3.5-0.8B and BGE-M3 exist. Gemini 3.8 Flash was not checked, and the cloud vendor is now open between Claude and GPT.

## Roadmap, gates and evaluation

Everything ships in the first release, but it is built in four layers and released only through five gates, so a feature that is not ready ships switched off.

&#91;embedded content: roadmap · 4 build layers, 5 release gates\]

The layers are built in order, and every gate must be passed before users see the release.

**Build order.** The order is internal, so each layer works before the next depends on it:

1. **Core app:** event log, regimens, reminders, game, privacy, accounts and backup, the phrase library, help cards and a static sourced FAQ.
2. **Local AI:** GLiNER logging, routing, the red-flag check and text mood check-ins.
3. **Pet voice:** BGE-M3 and Qwen answers, voice in and out, and optional step, sleep and mindfulness bonuses with widgets.
4. **Cloud Advisor:** gateway, consent tier, memory, rate limits and vendor evaluation.

**Gates.**

1. **Clinical review** of the configuration, FAQ, red-flag cards, 2-1-1 gating and prompt wording.
2. **Legal review** of the items in section 12, and the data controller entity.
3. **Reminder reliability.** Test on real phones from the Android makers common in Vietnam, where aggressive background limits can kill reminders, and on iOS, which limits pending notifications.
4. **Vietnamese evaluation.** Each AI feature must meet its own pass bar on our test set, including red-flag recall.
5. **Backup and restore.** A full round trip onto a new phone, including re-created reminders.

**Feature flags.** Every AI feature has a flag and a kill switch. A feature that misses its gate ships dark, and its non-AI fallback runs.

**Evaluation set.** About 200 realistic messages in Vietnamese and English covering logging, side effects, mood, red flags and questions, labeled by native speakers. Drafts are generated by a cloud model using no real user data, then reviewed by people. The set becomes fine-tuning data. It includes variants without diacritics, typos, regional words, English mixing, euphemisms and voice-recognition errors.

**Work to start early.** Packaging models on two platforms is the heaviest item, and GLiNER has no mobile build yet.

## Open items and decisions

Thirteen items are still open, and the first four gate the launch.

**Open**

| Item | Owner | Note |
| --- | --- | --- |
| Hotline and clinic list for the help cards | Product owner | Supplied locally |
| Clinical review of config, FAQ, cards and wording | Doctor friend | Record scope, version and date |
| Lawyer review and data controller entity | Product owner | Checklist in section 12 |
| Vietnamese evaluation set (about 200 messages) | Team and native speakers | Gate 4 |
| Red-flag categories and card wording | Draft next | Clinical review before launch |
| Pet answers: pinned facts or full paraphrase | Product owner | Pinned facts recommended |
| Default pet intensity (gentle, standard, strict) | Product owner |  |
| Timezone rule for travelers | Product owner | Warn and let the user choose is proposed |
| Advisor cost caps and rate limits | Product owner | Numbers needed |
| Advisor vendor: Claude or GPT | Product owner | Compare on the Vietnamese question set |
| Duress PIN in v1 or later | Product owner | Adds complexity |
| Injectable schedules and 2-1-1 wording | Doctor friend | Currently unverified |
| Pet memory settings: records recalled per reply, fade rates, list of sensitive labels | Product owner and doctor friend | Starting values in section 9 |

**Decided**

- All three regimens, on iOS and Android, everything in the first release behind feature flags.
- Non-profit, no purchases, rewards come from taking doses.
- A sad pet that waits and never leaves. Streak thresholds of about 2, 6 and 12 hours, freezes, and a never-resetting journey. Monthly cap on 2-1-1 rewards.
- Three pet intensity settings.
- Optional sign-in, a backup key held by the person, and silent automatic backup into their own cloud. Losing both the key and the phone loses the backup.
- Playdates deferred. Pet-only mode instead of a mini-game, and auto-camouflage on backgrounding.
- Pet answers through retrieval, with Qwen as an optional voice and a written phrase library as the baseline.
- Red flags use BGE-M3, GLiNER and language-free paths, with GLiNER fine-tuned later.
- The app comforts and points to real help. It is not a symptom lookup.
- The mood check-in starts when the user opens the pet, with no scheduled prompt. Five low days out of seven is the starting rule for a gentle suggestion to talk to someone.
- Words typed or spoken in a check-in are discarded after labeling. The pet remembers through labels only.
- The pet brings up only positive, neutral or resolved things and upcoming events by itself. Sensitive items are never named unless the user raises them first.
