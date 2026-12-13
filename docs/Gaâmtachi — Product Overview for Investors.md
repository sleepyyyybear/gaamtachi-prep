# Gaâmtachi — Product Overview for Investors

Oct 18, 2026 · @Kien Le

## Executive summary

Gaâmtachi is a free, non-profit mobile app that helps people in Vietnam take their HIV prevention medication (PrEP) on time, by turning adherence into the care of a virtual pet. It launches on iOS and Android, in Vietnamese and English.

The pet is happy when doses are taken and waits patiently when they are not. It never punishes, never leaves, and never takes away anything the user has earned. Behind the pet sits a separate clinical engine, set by clinician-approved rules, that decides what counts as "on time". The game can never change a medical ruling.

Three things set the product apart:

- **Shame-free adherence.** Honest logging is never worse than silently missing a dose, and growth is never undone by a bad week.
- **Discretion by design.** Neutral screens, reminders, and app camouflage reduce casual disclosure; the optional OS widget's pet expression can reflect dose status, so discretion is not guaranteed.
- **Safe, warm AI.** AI makes the pet kinder and easier to talk to, but every AI feature has a non-AI fallback, and safety-critical moments always use fixed, clinician-reviewed text.

Everything described here ships in the first release, with each AI feature behind its own quality gate. A feature that misses its gate ships switched off, and the app stays safe without it.

## The problem

PrEP only protects people who take it consistently, and in Vietnam the pills are often outside any system that supports the user day to day. Three forces make adherence hard.

- **Funding is fragile.** PrEP is not covered by national health insurance, and about 90% of its funding has come from donors ([PrEPWatch rollout report, June 2025](https://www.prepwatch.org/wp-content/uploads/2025/06/GettingRolloutRight_Vietnam_June2025.pdf)). Generic TDF/FTC has been approved since 2019 ([PrEPWatch](https://www.prepwatch.org/countries/vietnam/)), but the app cannot assume a clinic supplies the pills.
- **Stigma shapes behavior.** Our design assumes users need to keep their medication private from partners, relatives, roommates and coworkers. An app or reminder that says "PrEP" or "HIV" on the screen is a disclosure risk.
- **Shame backfires.** Punishing a missed dose pushes people toward quitting or logging inaccurately, the opposite of what prevention needs. We design against that.

Our opportunity is a private, kind, locally relevant tool that fits real life, including event-driven dosing and injectables as they enter the Vietnamese market.

## The product

Users care for a virtual pet that reflects how they are doing with their medication. Logging a dose is one tap, and the pet's mood responds. The pet is the only face of the app, so the product reads as a gentle pet game rather than a medical tool.

**Three regimens, one app.** Each follows a clinician-signed configuration, never hard-coded rules.

| Regimen | Who it serves | How the app helps |
| --- | --- | --- |
| Daily oral | Anyone prescribed daily PrEP | One dose per 24-hour slot, with reminders and on-time tracking |
| Event-driven 2-1-1 | Men who have sex with men only | Guided "missions" for each planned exposure. Any gap routes to advice, never to improvisation |
| Injectable | Clinic-administered | Calendar of due dates, reminders and an overdue advisory |

Lenacapavir stays behind a feature flag until it is approved in Vietnam.

**Beyond the dose.** The app forecasts pill supply and reminds users about a week before they run out. It prompts HIV tests roughly every three months, and lets users log clinic visits. Each of these earns a small reward, which encourages the full care routine and not only the pill.

**Flexible for real life.** Users can switch regimens at any time without a clinician gate, because blocking would push people to quit or log inaccurately. The streak pauses rather than resets, and any overdue dose is still judged under the old regimen, so a switch can never erase a miss.

**Accounts and continuity.** Signing in with Google is required before onboarding; Apple sign-in is hidden by default pending testing. Signed-in event history syncs with the account through the backend while the app is active and when it resumes. This is not a Drive or CloudKit file backup, has no backup key or restore screen, and is not end-to-end encrypted by the app. Web sign-in also supports account-history sync.

## Why it works: rewarding care, never punishing mistakes

The game layer is built so a hard week cannot become a guilt spiral. It reads the dose record and rewards taking doses, but it can never alter a clinical result.

- **Honesty is never the worst choice.** Logging a skipped dose, with a reason, costs no more than silently missing it, and earns a small reward.
- **A sad pet costs nothing already earned.** Coins never go negative. At four or more hours late, the pet simply waits with a small bag, and one log cheers it up. It never leaves.
- **Growth never resets.** A second track counts total days cared for. The pet grows through stages on this count, with milestones such as "100 days together". A broken streak affects only the streak.
- **Forgiving streaks.** Users get about two freezes a month, plus more at milestones. Mildly late doses keep the streak with fewer coins.
- **Messages match clinical reality.** A daily dose a few hours late still counts, and the pet says so.
- **Nothing health-related can be bought.** There are no purchases, no limited-time offers and no real-world prizes. Coins buy outfits, rooms, toys and voices only. This keeps logs honest, because there is nothing to gain by faking them.

Users also choose how firm the pet is: gentle, standard or strict. 2-1-1 users earn rewards for completing missions correctly, capped monthly, so the app never pays for more exposure events.

The design is deliberate: separate pet mood thresholds from clinical windows, so the pet's feelings never overstate the medical stakes.

## Privacy and discretion by design

The app is designed to reduce casual disclosure to a partner, relative, roommate or coworker, not to guarantee that nobody can infer health status. The optional OS widget's pet expression reflects dose status, and signed-in event history is stored on the backend.

| Surface | What we do |
| --- | --- |
| App name, icon, store listing | Neutral pet-game name from day one, with no PrEP or HIV wording anywhere |
| Notifications | Neutral, user-editable wording such as "Time to feed your pet". Local only, so no server push carries text |
| Pet sounds and voice | On by default; audio can reveal app use in public and can be turned off in Privacy and reminders |
| Widget and app switcher | The app maintains widget display data automatically; the optional OS widget can reflect dose status. Settings has no widget switch or setup panel. The app-switcher cover is controlled by the optional hide-on-leave setting |
| Hide-on-leave | Off by default; when enabled, a privacy cover hides app content after it leaves the foreground |
| Access | A separate app PIN, plus an optional duress PIN that opens pet-only mode |
| System traces | Nothing written to Apple Health or the calendar, and the app stays out of system search |
| Network | Neutral domain names. Server IP addresses are not logged |

**Camouflage is the product, not an add-on.** Because the app is genuinely a pet game, hiding the health layer leaves something that looks and behaves normally.

**Account-history sync and privacy.** Signed-in event history is synchronized through the backend; the server copy is not end-to-end encrypted by the app. There is no user-owned Drive/iCloud backup, backup key, or restore flow. This creates a real server-side privacy responsibility: minimize the synced data, protect access, document retention, and review the backend's security and deletion controls before release.

**Privacy trade-offs are the user's choice.** Hidden reminders are easier to miss, so users choose their own visibility level, with the trade-off explained, and the pet nudges them toward a reminder style that works.

**Consent is explicit.** Nothing is pre-ticked. A consent ledger records what each user agreed to, and users can read an audit log. The current Settings menu has no account-deletion action; server-side deletion, retention, and any legal exceptions must be confirmed and documented before release. The app does not keep persistent Advisor memory.

## Trust and safety

Gaâmtachi comforts people and points them to real help. It is not a symptom checker and does not play doctor.

**Clinical oversight.** Every timing rule lives in a versioned configuration that a clinician signs off on, with its source, date and reviewer recorded. Before launch, a clinician reviews the configuration, the FAQ, the red-flag cards, the 2-1-1 eligibility gating and the wording of sympathy prompts. We record what was reviewed, which version and when, and we do not use a reviewer's name as an endorsement without their agreement.

**A safety net that works offline in Pet Chat.** Local Pet Chat checks watch for moments that need real help: possible exposure (PEP works best within 72 hours), warning symptoms, crisis or self-harm, allergic reaction, and coercion or abuse.

- Detection leans toward catching too much rather than too little. We target 95% or higher recall, with about one false prompt per 20 normal messages (both proposed targets, to be confirmed on our test set).
- A permanent "Something happened / I need help" button needs no language understanding at all.
- In Pet Chat, when a flag is raised, the pet asks gently, then shows a fixed card with one clear next step and a button to call a hotline or open a clinic list.
- Advisor crisis questions are sent to the gateway after on-device redaction; the Advisor does not locally intercept or route them. When optional cloud triage is enabled, Google's Decision 1 receives the redacted question to classify crisis intent and route it to the fixed Help screen. With cloud triage disabled, a deterministic backend urgent-question check runs before answer generation; there is no on-device crisis fallback if the gateway is unavailable.

**Mood check-ins without a questionnaire feel.** Users tap one of five faces. The current flow records the selected mood label; reflective themes, trend detection, and cross-session memory are not implemented.

**Honest about its limits.** The app never says "I checked and you're fine". The pet describes itself as a little pet who may not understand everything, and the help button stays visible.

## AI strategy: private by default, cloud only by consent

AI makes the pet warmer and the app easier to use, but it never carries the safety of the product. Models propose, and rules and the user decide. Every record the app creates from natural language goes through a confirmation card first.

**On-device first, with local Chat on supported devices.** A cascade handles each message with the first layer able to answer it, from deterministic rules through on-device models, and only then, with explicit consent, the cloud. AI Advisor is the default chat mode. On eligible non-web devices, the composer model picker offers Gaâmtachi; selecting it shows a setup warning, and verification or downloads begin only after confirmation. Setup progress is visible and can be cancelled back to Advisor. Web and unsupported devices do not show the model picker. The FAQ remains available in its separate tab, and the optional semantic safety net and remote AI Advisor are separate features. See [the local AI setup guide](local_ai_alpha.md).

**Local Chat uses retrieved guideline text, but does not verify generated facts.** On supported devices, retrieval and prompting are intended to ground the answer in reviewed material. The app does not independently verify that generated claims are accurate or supported by citations; see the [output-guard removal note](advisor_output_guard.md). When it does not know, the pet is instructed to say so and point to real help.

**No persistent pet or Advisor memory.** The current app does not extract or recall personal memories across sessions. Mood check-ins save the selected mood label, not optional free text; Advisor chat has no persistent cross-question memory or link to a memory screen. A future memory feature would require a separate product, privacy, and consent review.

**Accessible across device tiers.** Core adherence features remain available regardless of local inference eligibility. The Pet Chat model picker is shown only when the device has a supported inference backend and the app is not on web; AI Advisor remains the default chat mode when Pet Chat is unavailable. The FAQ remains in its separate tab and presents reviewed English or Vietnamese questions and answers, with search and expandable rows; it does not initialize or download local chat models. Using Advisor still requires its separate opt-in.

**Optional cloud Advisor.** For questions the local layers cannot answer, users can opt in to an AI Advisor. It is labeled as AI and designed to use retrieved guideline content, but the app does not verify generated claims or citations for medical accuracy. It must not diagnose, prescribe or suggest changing a regimen.

An optional, separately gated Google Decision 1 router screens each eligible, consented online Advisor question before answer generation. It distinguishes greeting, casual chat, abusive or prompt-attack input, suicidal intent, app-help requests, and medical questions. Greeting/chat/boundary cases receive fixed text; app-help opens the existing FAQ; a crisis opens Help; only medical questions enter the retrieval-and-answer pipeline. The router is independent of the optional retrieval reranker, and both are disabled by default until the coordinated app/backend rollout and privacy review.

Online Advisor questions, including potentially sensitive or crisis content, are sent to the gateway after on-device redaction. Cloud routing additionally sends the redacted question to Google, so consent wording and data-transfer review must explicitly cover that use. Classification may incur provider usage or cost even when no answer is generated and no monthly Advisor allowance is used. Only medical requests consume that monthly allowance; per-request abuse throttles continue to apply to every category. A classifier failure does not fall through to medical answer generation, and the client does not provide a local crisis fallback.

For a reader-facing summary of the Chat and FAQ experience, see the [product FAQ](FAQ.md).

- All traffic goes through a gateway we control, which checks consent, receives the question after on-device identifier redaction, keeps vendor keys off the phone and logs operational outcomes but never message text. Asking needs a sign-in, used for the medical monthly allowance and request throttles. While the person waits, the Advisor shows a generic localized loading label with punctuation animated locally; no progress-only model call or generated progress detail is used. The app validates the response structure but does not screen generated text for safety or medical accuracy; any upstream safety checks must be evaluated independently before deployment.
- The Advisor sees structured summaries (for example, "took 6 of 7 doses, 9 days of supply left"), not the dose log or journal.
- The Advisor has no persistent cross-question memory feature in the current app. The chat does not link to a "What the Advisor remembers" screen.
- The answer-generation provider/model is configurable and should be compared on the same Vietnamese PrEP question set. Google Decision 1 is a separate, optional classification and reranking service, not the answer generator.

## Model, costs and sustainability

Gaâmtachi is a non-profit and free to use. It has no purchases and no marketing email, and its rewards carry no real-world value. Funding therefore comes from donors and mission-aligned investors, which fits a field where about 90% of PrEP funding has come from donors.

**Our cost structure is deliberately light.**

- **On-device AI can keep cloud spend low.** Gaâmtachi Chat runs locally after setup on supported devices, avoiding per-message charges. Setup is lazy and does not run on app startup or while using the FAQ. The cloud Advisor remains the principal variable AI cost.
- **Account-history sync has an operational cost.** Event history is stored on the backend, rather than in a user's Drive or iCloud; storage, access controls, retention, and deletion are backend responsibilities.
- **The cloud Advisor is the main running cost.** Medical requests use a monthly per-user allowance, while per-request rate limits also protect nonmedical routes. Optional Decision 1 classification can incur Google provider cost without consuming that monthly allowance, so classification usage must be measured separately. The default medical cap is 30 questions per person per month; other limits are still to be tuned.
- **No clinicians on payroll in v1.** Until funds or volunteers allow human clinicians, the Advisor is the only advice channel, and it is never called a clinic. A "flag for human review" button, shared only with consent, lets volunteers or clinicians plug in later.

**Why this is a credible foundation for funders.** Because every AI feature has a non-AI fallback and a kill switch, the product's safety and cost do not depend on any single vendor or model. We can switch or combine AI vendors through our gateway without shipping an app update.

**Impact measurement.** Account-history sync is not end-to-end encrypted by the app, so synced event data must be treated as sensitive backend data. Any impact measurement still needs an explicit opt-in, minimization, and aggregate-only design; the metrics, safeguards, and consent model are open items to agree with funders.

## Roadmap and launch gates

Everything described here ships in the first release, built in four layers and released only through five gates. A feature that is not ready ships switched off, and its non-AI fallback runs.

&#91;embedded content: roadmap · 4 build layers, 5 release gates\]

Layers are built left to right so each works before the next depends on it. Nothing reaches users until every gate passes.

**What each gate protects**

1. **Clinical review.** Configuration, FAQ, red-flag cards, 2-1-1 eligibility gating and prompt wording are reviewed, with scope, version and date recorded.
2. **Legal review.** The Vietnamese privacy-law checklist is cleared and the data controller entity is named.
3. **Reminder reliability.** Tested on real phones from the Android makers common in Vietnam, where background limits can kill reminders, and on iOS, which limits pending notifications.
4. **Vietnamese evaluation.** Each AI feature meets its own pass bar on a test set of about 200 messages, including red-flag recall.
5. **Account sync and deletion.** Verify event-history synchronization, logout behavior, and account-data deletion at their service boundaries; do not treat these as end-to-end encrypted backup or restore.

**The heaviest early work** is packaging the AI models on two platforms, because the entity-detection model has no mobile build yet. We start it first.

## Risks and how we manage them

The largest risks are clinical accuracy, legal readiness and AI quality in Vietnamese. Each has a named control, and each launch gate exists to retire one of them.

| Risk | Why it matters | How we manage it |
| --- | --- | --- |
| Clinical rules are wrong | Injectable schedules and 2-1-1 wording are drafted but not yet verified against current national guidelines | Rules live in versioned, clinician-signed configuration, with a launch gate for clinical review. Lenacapavir stays flagged off until approved |
| Legal readiness | Vietnam's Personal Data Protection Law applies from 1 January 2026. Health data is sensitive, and the small-business grace period does not apply to us. The data controller entity for a non-profit is not yet set | A Vietnamese privacy lawyer reviews a prepared checklist before launch, as a gate. Consent, deletion and audit logs are already designed in |
| Advisor counted as medical advice | Individual guidance may fall under telemedicine rules | Advisor limited to education and adherence support, labeled as AI, and the line confirmed by counsel |
| AI weaker in Vietnamese than expected | The small models' Vietnamese quality is unproven, and the entity-detection model has no mobile build yet | Written phrases and retrieval as baseline. A Vietnamese evaluation set of about 200 messages gates each AI feature. A feature that fails ships off |
| Missed red flag | A user in need does not get help | Recall-first thresholds, language-free help button, fixed clinician-reviewed cards, and detection that works offline |
| Reminders fail on some phones | Aggressive background limits on common Android makers can kill reminders | A dedicated reliability gate on real phones in the Vietnamese market and on iOS |
| Account-history exposure | Signed-in event history is stored server-side and is not end-to-end encrypted by the app | Minimize synced data and verify backend access, retention, transport, and deletion controls before release |
| Discretion trades off against adherence | Hidden reminders are easier to miss | Users choose their own visibility level, and the pet nudges toward a style that works |
| Advisor running cost | The main variable cost for a non-profit | Per-user cap, rate limits, caching and a cheaper-model fallback |

## Open decisions and what we need

Four items gate the launch, and they are where partners and funders can help most.

| Gating item | Owner | Why it matters |
| --- | --- | --- |
| Hotline and clinic list for help cards | Product owner | Local, verified referral paths for every safety card |
| Clinical review of rules, FAQ, cards and wording | Clinician partner | Required before any user sees the app |
| Legal review and data controller entity | Product owner with Vietnamese counsel | Required under the 2026 personal data law |
| Vietnamese evaluation set (about 200 messages) | Team and native speakers | Decides which AI features ship on or off |

**Further decisions in progress:** whether pet answers use pinned facts (recommended) or full paraphrase, default pet intensity, a timezone rule for travelers, Advisor cost caps, the Advisor vendor (Claude or GPT), whether the duress PIN ships in v1, and whether a cross-session memory feature should ever be introduced.

**Where we would value support:**

- Introductions to Vietnamese clinicians and community organizations who can review content and supply local referral lists.
- Funding for the Advisor's running costs and for human clinician access, which is a planned later addition.
- Legal and regulatory guidance on data protection and on how AI-based advice is classified.
- Native-speaker annotators for the Vietnamese evaluation set.
