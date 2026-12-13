---
sessionId: session-261212-152410-o51o
---

# Requirements

### Overview & Goals
Resolve the operational and user-facing issues around backend backup sync: make the required Firestore query index an explicit operator setup item, prevent backend sync latency from holding up sign-in, and add enough safe diagnostics to identify Firestore/gRPC failures.

### Functional Requirements
- Document how to provision the `user_activities` composite index in the same Firestore project/database used by the API, and how to confirm it is ready.
- Do not require a seed document for normal operation. If an operator needs `user_activities` visible before the first real event, allow a placeholder whose string-typed `subjectHash` cannot match the API's byte-typed real-user hashes.
- After identity authentication succeeds, let the user proceed without waiting for backend backup pull/push. Keep the Drive/iCloud lookup awaited because it determines restore versus onboarding navigation.
- Preserve the existing background retry/notice behavior for backup-sync failures.
- Include the gRPC status code and message in structured diagnostics for errors wrapping a gRPC status; continue omitting arbitrary non-gRPC error text.

### Scope
**In scope:** `backend-go/README.md`, `backend-go/internal/observability/errors.go` and its tests, `backend-go/internal/firestore/store_integration_test.go`, `backend-go/internal/httpapi/server_test.go`, `flutter/lib/store/app_store.dart`, and backup-sync tests.

**Out of scope:** changing `backend-sync` responsibilities, automatically seeding Firestore application data, logging arbitrary non-gRPC error text, or changing the Drive/iCloud restore flow.

# Technical Design

### Current Implementation
- `backend-go/internal/firestore/store.go` queries `user_activities` by `subjectHash` and `cursor`; its composite index is described in `backend-go/firestore.indexes.json`. The repository has no Firebase CLI config or index deployment workflow, while `backend-go/README.md` distinguishes the API's Firestore account store from the Python `backend-sync` job.
- `AppStore.signInAtStart` in `flutter/lib/store/app_store.dart` awaits `syncBackendBackup` before the Drive/iCloud lookup. `syncBackendBackup` already reports failures through `backendBackupNotice` and uses the existing periodic retry mechanism. `flutter/test/app_store_backend_backup_test.dart` currently expects the backend requests to complete before sign-in returns.
- HTTP handler errors use `observability.ErrorAttrs` through `Server.logError`; `backend-go/internal/observability/errors.go` intentionally avoids serializing error text, and its tests enforce that privacy behavior.

### Proposed Changes
- Extend the Firestore section of `backend-go/README.md` with operator-console steps based on the committed index definition: collection group `user_activities`, `subjectHash` ascending and `cursor` ascending; explain how to verify the index is `READY` in the API's configured project/database. Include the existing payload-field exemptions as applicable and clarify that neither a seed document nor `backend-sync` is needed. A successful pull query on an empty/nonexistent collection should return an empty page; actual Firestore query failures must remain errors and must not be hidden as “no data.”
- In `AppStore.signInAtStart`, start the initial backend sync as a handled background operation after successful identity sign-in, retaining `startNewHistoryIfEmpty: true`; continue to await the separate cloud-backup lookup and preserve its restore routing. Keep sync failures visible through the existing notice/retry behavior.
- Add gRPC status-code and status-message metadata to `observability.ErrorAttrs` when the error wraps a gRPC status; retain existing error-type and stack metadata and do not log arbitrary non-gRPC error text.

### Architecture Diagram
```mermaid
graph LR
  UI[Login UI] --> Store[AppStore]
  Store --> Identity[Identity provider]
  Store -->|await| Cloud[Drive or iCloud lookup]
  Cloud --> Route[Restore or onboarding]
  Store -->|background| Sync[Backend backup sync]
  Sync --> API[Advisor HTTP API]
  API --> FS[Firestore adapter]
  FS --> DB[Firestore data and index]
  API --> Obs[Structured error diagnostics]
  Ops[Operator console setup] --> DB
```

The index remains a separately provisioned database resource; application sync does not initialize collections. Backend sync remains an optional background operation after authentication, while cloud-file lookup continues to inform the immediate navigation choice.

### Risks
- Starting sync in the background can expose races if its initial pull hydrates local history while the user is already entering data; retain the sync service's existing serialization/checkpoint behavior and add a delayed-response regression test.
- Console-managed indexes can drift from `firestore.indexes.json`; document the JSON as the canonical field specification and include the project/database readiness check.

# Testing

### Validation Approach
- Update `flutter/test/app_store_backend_backup_test.dart` to verify sign-in can return while backend sync is still pending, and that sync still pulls/restores or pushes/registers once it completes. Confirm failed sync remains non-fatal and records the existing backup notice/retry path.
- Extend `backend-go/internal/observability/errors_test.go` to verify a wrapped gRPC status produces structured code and message fields while ordinary Go error text remains absent.
- Validate `backend-go/firestore.indexes.json` remains valid JSON and that README instructions match its `user_activities` fields and the configured Firestore project/database.
- Verify an empty `user_activities` collection returns an empty Firestore page and the sync HTTP endpoint responds `200`; do not convert genuine Firestore query failures into empty pages.

# Delivery Steps

### ✓ Step 1: Document operator-managed Firestore index setup
Operators can provision and verify the backup-events composite index without confusing it with collection creation or `backend-sync`.
- Update the Firestore setup section in `backend-go/README.md` with console steps for the `user_activities` index on `subjectHash` ascending and `cursor` ascending.
- Document the existing `event` and `eventJSON` field exemptions represented by `backend-go/firestore.indexes.json` and how to verify the index is `READY` in the configured project/database.
- State that no seed document or collection pre-creation is needed and that `backend-sync` does not manage these indexes.

### ✓ Step 2: Move initial backend backup sync off the sign-in critical path
Successful identity sign-in can continue to the existing restore/onboarding decision while backend backup sync proceeds independently.
- Update `AppStore.signInAtStart` in `flutter/lib/store/app_store.dart` to launch `syncBackendBackup(startNewHistoryIfEmpty: true)` as a safely handled background operation.
- Continue awaiting the Drive/iCloud lookup and preserve its restore versus onboarding outcomes.
- Preserve existing sync notices and periodic retry behavior; update `flutter/test/app_store_backend_backup_test.dart` to assert that a delayed backend request does not delay sign-in and that sync still completes correctly.

### ✓ Step 3: Add safe gRPC status diagnostics
Logs for Firestore-backed failures include a structured gRPC status code without exposing error messages.
- Extend `observability.ErrorAttrs` in `backend-go/internal/observability/errors.go` to add the gRPC code when the error is or wraps a gRPC status.
- Keep raw error text out of structured logs and retain the current error type and stack fields.
- Add tests in `backend-go/internal/observability/errors_test.go` for wrapped gRPC statuses and privacy-safe output.

### ✓ Step 4: Document a safe manual collection placeholder
Operators who need `user_activities` visible before a real backup event can create an isolated placeholder without affecting real-user pulls.
- Update the Firestore README guidance to distinguish normal automatic collection creation from optional manual visibility setup.
- Document a placeholder document with a non-user `subjectHash` and the fields expected by the Firestore adapter; clarify this does not resolve an index failure.

### ✓ Step 5: Verify empty backup pulls return success without seeding
An absent `user_activities` collection represents no backup events, while real Firestore query errors remain visible.
- Add Firestore integration coverage for pulling from an empty collection before any backup event is written.
- Add HTTP API coverage that a user with no backup events receives `200` and an empty event page.
- Do not add startup seed documents or suppress Firestore query errors such as missing-index failures.

### ✓ Step 6: Include gRPC status messages in error diagnostics
The backup-pull failure log includes the provider's gRPC status message to help trace the failure, while arbitrary Go error text remains excluded.
- Add a `grpc_message` field to `observability.ErrorAttrs` only when the error wraps a gRPC status.
- Add tests that confirm the wrapped status message is logged and ordinary Go error text is not.
- Keep the existing gRPC code, error type, and stack diagnostics.