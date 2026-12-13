---
sessionId: session-261212-131346-1sv9
---

# Requirements

### Overview & Goals
Add authenticated backend backup/restore for web and native clients using the existing append-only `AppEvent` log. Backend sync becomes the primary path; Google Drive/iCloud remain available during transition or as fallback.

### Functional Requirements
- Provide a pair of APIs to push event batches and pull remote events incrementally, scoped to the signed-in account.
- Successful authenticated sign-in enables backend backup on existing native clients and web. On first sign-in, pull and merge remote history before pushing local-only events; thereafter, sync both directions on the existing backup cycle. Web sync runs while the app is open and cannot run while the browser is closed.
- The legacy Drive/iCloud opt-in and settings continue to control those providers only. Backend transfers do not require client-side backup encryption; protect them through authenticated, subject-scoped access, TLS, and backend/platform storage safeguards.
- Keep event uploads idempotent and bounded; expose aggregate event/byte counts for operational metrics without logging event payloads.
- Support simultaneous devices on one account: concurrent/offline event uploads converge through append-only, event-ID-based merging without last-write-wins replacement; each device maintains its own pull cursor and retries safely.
- Ensure the existing account-data erase flow also removes backend backup records.

### Out of Scope
- Replacing or migrating existing Drive/iCloud backups in this change.
- A new standalone analytics/metrics data pipeline or a third backup-management API.

# Technical Design

### Current Implementation
- `flutter/lib/store/app_store.dart` owns backup scheduling, login startup, and pull-then-push orchestration. `BackupService.sync()` in `flutter/lib/data/backup/backup_service.dart` merges via `EventRepository.appendAll` and avoids repeat uploads using persisted uploaded event IDs in `flutter/lib/data/backup/backup_state.dart`.
- `flutter/lib/data/backup/backup_provider.dart` is a file/key abstraction for encrypted Drive/iCloud backups; keep it separate from the account-linked API service. Web startup currently has no cloud provider configured.
- `backend-go/internal/httpapi/server.go` registers `/v1/...` routes and authenticates sessions. `backend-go/internal/accountstore/accountstore.go` is the shared interface implemented by `backend-go/internal/store/store.go` and `backend-go/internal/firestore/store.go`.
- The MySQL schema is maintained as Alembic migrations under `data-pipeline/migrations/versions/`; `data-pipeline/tests/test_database_migrations.py` validates migration behavior. `EraseSubject` already centralizes backend account-data removal.

### Key Decisions
- Store immutable events independently, keyed by account and event ID, rather than storing a whole snapshot. This matches the local event log, enables idempotent multi-device merges, and avoids Firestore’s per-document size limit.
- Issue an opaque, monotonically increasing per-subject cursor on first insert, with sequence allocation and event insertion atomic so simultaneous uploads cannot create ambiguous ordering or skipped pages. Duplicate event IDs do not create new records or cursors; a conflicting payload for an existing ID is rejected.
- Treat devices as independent sync clients: each persists its own pull cursor and upload checkpoint, while the server's event set is shared by the authenticated subject. Serialize overlapping sync runs within one app instance; retries across devices remain safe through idempotent event IDs.
- Keep backend sync as a separate Flutter service from the encrypted file-provider interface. Persist its pull cursor and uploaded-ID checkpoint so retries and subsequent cycles remain incremental.

### API and Data Contracts
- `PUT /v1/advisor/backup/events`: authenticated batch upload of serialized `AppEvent` objects; return accepted and duplicate counts. Bound request bytes and event count independently of the current small JSON body limit.
- `GET /v1/advisor/backup/events?after=<cursor>&limit=<n>`: return the next ordered page, opaque `nextCursor`, and `hasMore`. On initial restore, omit `after` to read from the beginning.
- Derive the subject only from the authenticated session; never accept an account identifier from the client. Advance each device's saved cursor only after returned events have been merged locally.
- Make a batch upload atomic with respect to event inserts and cursor allocation. If two devices upload the same event, accept one stored record and report the other as a duplicate; reject an event-ID/payload mismatch without overwriting the original.

### Storage Model
- MySQL: add `advisor_backup_events` with `subject_hash`, `event_id`, server cursor, JSON event payload, and creation timestamp; primary key `(subject_hash, event_id)`, unique `(subject_hash, cursor)`, and an index supporting subject/cursor pagination. Allocate cursors while locking per-subject cursor state in the same transaction as inserts, serializing concurrent writers for that subject.
- Firestore: store one event document at `userActivities/{documentId}`, where `documentId` is deterministic from the subject and event ID. Each document has `subjectHash`, `eventId`, `cursor`, object `event`, canonical `eventJSON` for exact numeric round-tripping, and server `createdAt`; keep per-subject sequence state separately at `userActivityState/{subjectHash}`. Use a transaction to check event IDs and sequence state, then atomically create event docs and advance state; bound batches to transaction/write limits. Index `subjectHash` plus `cursor`, and exclude `event` and `eventJSON` from unnecessary indexing.
- Extend `EraseSubject` in both stores to delete event records and cursor state. Add the corresponding Alembic revision in the data-pipeline migration chain.

### File Structure
- Modify `backend-go/internal/accountstore/accountstore.go`, `backend-go/internal/httpapi/server.go`, `backend-go/internal/store/store.go`, and `backend-go/internal/firestore/store.go`.
- Add `data-pipeline/migrations/versions/0004_backup_events.py` and update migration tests as needed.
- Add `backend-go/firestore.indexes.json` for the `userActivities` pagination index and unindexed payload fields.
- Add `flutter/lib/data/backup/backend_backup_sync.dart`; integrate it with `flutter/lib/store/app_store.dart`, `flutter/lib/data/backup/backup_state.dart`, the authenticated API client, and web bootstrap wiring.

### Risks and Safeguards
- Enforce per-batch and per-event size limits to protect request handling and Firestore writes; paginate pulls and persist each device's cursor only after local append succeeds.
- Concurrent writes contend on per-subject cursor state; use atomic transactions and bounded retry behavior so clients can retry safely without duplicates or cursor gaps.
- Avoid backup payloads in logs. Keep server authorization subject-scoped and ensure account erasure covers both event and cursor data.
- Web timers operate only while the app is active; use first-login restore and resume/periodic sync when the app is open.

# Testing

### Validation Approach
- Go handler tests: unauthenticated rejection, subject isolation, pagination/cursor ordering, idempotent duplicates, conflicting IDs, oversized batches, and erase behavior.
- Store tests: verify MySQL schema/migration and Firestore event/state reads, writes, cursor allocation, and subject deletion; include simultaneous same-subject uploads to confirm unique events, deterministic cursor pagination, no skipped records, and safe retry behavior; use the existing Firestore emulator conventions where available.
- Data-pipeline tests: upgrade/downgrade the new Alembic revision and assert the resulting MySQL backup schema and indexes.
- Flutter tests: sign-in enables sync on native and web, first-login pull-before-push, merge without duplicate events, checkpoint persistence after successful merge/upload, retry after failures without cursor loss, and web periodic sync while active.
- Regression-check existing Drive/iCloud backup flows and opt-in behavior.

# Delivery Steps

### ✓ Step 1: Add subject-scoped event storage to MySQL and Firestore
Both backend stores persist immutable backup events with per-account cursors and remove them during account erasure; simultaneous writers cannot duplicate events or skip cursor pages.
- Extend `accountstore.Accounts` with bounded event push and cursor-based pull operations.
- Implement per-subject event-ID uniqueness and atomic cursor allocation in `backend-go/internal/store/store.go` and `backend-go/internal/firestore/store.go`, using a transaction/lock on subject state for each bounded batch.
- Test two concurrent uploads for duplicate IDs, distinct IDs, cursor ordering, and retry after transaction contention.
- Update each store’s `EraseSubject` path to remove backup events and cursor state.
- Add `data-pipeline/migrations/versions/0004_backup_events.py` and migration coverage for the MySQL event table, indexes, and cursor state.

### ✓ Step 2: Expose authenticated backup push and pull APIs
The Go backend provides the two bounded, authenticated endpoints needed for idempotent event sync.
- Register `PUT /v1/advisor/backup/events` and `GET /v1/advisor/backup/events` in `backend-go/internal/httpapi/server.go`.
- Derive subject ownership from the existing session middleware; validate payload and batch limits, return duplicate/accepted counts, and paginate GET results with an opaque cursor.
- Add handler and store tests for authorization, isolation, retries, pagination, conflicting IDs, limits, and erase behavior; ensure request logging excludes event content.

### ✓ Step 3: Integrate first-login and periodic client sync
Successful sign-in enables backend event sync on web and native clients without changing the Drive/iCloud file protocol; separate devices converge without overwriting each other's history.
- Add `flutter/lib/data/backup/backend_backup_sync.dart` to call the API and use the authenticated session client.
- Persist a per-install pull cursor and upload checkpoints using the existing secure backup-state conventions; merge pulled records through `EventRepository.appendAll` before advancing the cursor.
- Prevent overlapping sync runs within one app instance, and verify two simulated devices can push distinct events concurrently, pull the union, and safely retry shared events.
- Wire sign-in-triggered first-login restore and ongoing pull-then-push into `flutter/lib/store/app_store.dart`; enable the backend path in web bootstrap and run periodic/resume sync while the web app is active.
- Keep existing backup opt-in/settings limited to legacy providers; test native/web sign-in activation, initial restore, merge/idempotency, successful checkpoints, offline retries, and active-web periodic sync.