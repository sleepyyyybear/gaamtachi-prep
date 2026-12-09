---
sessionId: session-261209-230301-52ox
---

# Requirements

### Overview & Goals
Add Firestore as a selectable runtime account store for the Go API, retaining MySQL as the default option. Each API instance initializes and connects to exactly one selected runtime store.

### Scope
- Cover account sessions, consent, monthly usage, subject erasure, health checks, and scheduled cleanup.
- Keep the existing API behavior and preserve the current MySQL implementation as a supported backend.
- Keep Python corpus synchronization on MySQL; this work does not replace its schema, migrations, or sync process.
- Do not add dual writes or automatic backfill. Changing providers selects a separate store; existing MySQL records remain there, and Firestore starts with its own account state.

### Acceptance Criteria
- `ACCOUNT_STORE` selects `mysql` or `firestore`, defaults to `mysql`, and rejects unsupported values or missing configuration for the selected backend.
- Only the selected backend is initialized and used for API account operations, readiness checks, cleanup, and shutdown.
- Firestore preserves hashed-identifier storage, UTC monthly usage limits, session expiration/revocation, consent withdrawal behavior, and account erasure semantics.
- The Firestore client uses server-side Application Default Credentials or workload identity; no Firestore credentials or account data are added to Flutter, and raw identity tokens or Advisor question/answer content are not stored there.
- Operator documentation explains that selecting Firestore is not a migration from MySQL and that backend-sync remains MySQL-based.

# Technical Design

### Current Implementation
- `backend-go/internal/httpapi/server.go` declares the `Accounts` interface for handlers.
- `backend-go/internal/store/store.go` implements the MySQL account operations and also exposes `Ping`, `Cleanup`, and `Close`; usage caps are enforced in one atomic upsert, and account erasure uses a SQL transaction.
- `backend-go/cmd/advisor/main.go` opens the concrete MySQL store directly, passes it as `Accounts`, uses it for readiness, and runs its daily cleanup.
- `backend-go/internal/config/config.go` currently requires `DATABASE_URL`. `docker-compose.yml` configures MySQL for both the app and backend-sync; `.env.example` and `backend-go/README.md` document the current setup.

### Key Decisions
- Introduce a provider-neutral runtime-store contract and factory, selected once at startup. The contract combines the existing account operations with `Ping`, `Cleanup`, and `Close`; `httpapi` depends only on the account-operation portion.
- Keep the current `internal/store.Store` as the MySQL adapter and add a separate `internal/firestore` adapter using the official Go Firestore client. The factory initializes only the selected adapter.
- Default to MySQL for compatibility. Require `DATABASE_URL` only when MySQL is selected; Firestore uses a project ID, the default database unless configured otherwise, and Application Default Credentials. Support the standard Firestore emulator host for local integration testing.
- Treat switching stores as selecting a different dataset, not as migration; do not introduce dual-write or backfill behavior in this change.

### Proposed Changes
- Add an `internal/accountstore` package for the shared `Accounts` and runtime lifecycle contracts and the backend-selecting factory. Move the handler-facing account contract out of `httpapi/server.go` and update `cmd/advisor/main.go` to use the selected runtime-store interface for API access, readiness, cleanup, and shutdown.
- Adapt the existing MySQL implementation to that contract without changing its externally visible behavior or SQL schema.
- Add the Firestore adapter and dependency in `backend-go/go.mod`. Store only hashed subject/token identifiers and existing metadata: account consent, session provider/expiry/revocation, and one usage count per account and UTC month.
- Enforce monthly-cap increments and refunds transactionally; authenticate sessions only when unexpired and not revoked, retaining throttled sliding renewal; withdrawing consent must not reset usage.
- Implement subject erasure and retention cleanup using bounded, retry-safe batches. Erasure must remove account, usage, and matching sessions and must not report success until deletion is complete; authentication must check expiration even if cleanup or Firestore TTL deletion has not run.
- Add provider and Firestore settings to `internal/config/config.go`; update `docker-compose.yml` and `.env.example` for API runtime selection while leaving backend-sync's MySQL configuration intact. Document Firestore setup, IAM/ADC, local emulator use, and the non-migrating provider switch in `backend-go/README.md`.

### Architecture Diagram
The factory initializes exactly one adapter per API process; backend-sync remains a separate MySQL consumer.

```mermaid
graph LR
  C[Config] --> F[Runtime store factory]
  F -->|mysql selected| M[MySQL adapter]
  F -->|firestore selected| FS[Firestore adapter]
  M --> R[Runtime store contract]
  FS --> R
  R --> A[HTTP API accounts]
  R --> O[Readiness cleanup shutdown]
  P[Python backend-sync] -->|MySQL unchanged| DB[MySQL]
```

### Risks
- Firestore transactions must preserve the usage cap under concurrent requests; tests must exercise the cap at contention, not just sequential increments.
- Firestore does not provide relational cascade deletion. Erasure and cleanup need bounded pagination, retry-safe handling, and completion checks.
- Provider switching without backfill means prior sessions, consent, and usage remain in MySQL and are not visible to Firestore; operators must account for this before switching.

# Testing

### Validation Approach
- Extend `backend-go/internal/config/config_test.go` to cover the MySQL default, valid Firestore selection, conditional backend requirements, and rejection of unknown providers.
- Preserve and run the existing MySQL integration coverage in `backend-go/internal/store/store_integration_test.go`; verify the MySQL adapter still satisfies the shared contract.
- Add Firestore emulator integration coverage for the new adapter and factory. Avoid requiring production credentials for automated tests.

### Key Scenarios
- Verify only the selected adapter is initialized and used for readiness, cleanup, and close.
- Verify session create/lookup/expiry, throttled renewal, and revocation; consent grant/withdrawal must preserve monthly usage.
- Run concurrent usage increments at the monthly cap and confirm no request exceeds it; verify refunds and UTC month boundaries.
- Verify subject erasure deletes account, usage, and sessions, including multiple batches and safe retries; verify cleanup removes expired/revoked sessions and usage older than the existing 13-month retention window.
- Run `go test ./...` and the Firestore emulator integration tests; verify the Compose and documentation examples keep backend-sync on MySQL while the Go API selects one runtime store.

# Delivery Steps

### ✓ Step 1: Establish the shared runtime-store contract and preserve MySQL
The Go API uses a provider-neutral runtime-store contract, with MySQL still the default backend.
- Add `backend-go/internal/accountstore` contracts for account operations and lifecycle (`Ping`, `Cleanup`, `Close`), and move the handler-facing `Accounts` contract out of `backend-go/internal/httpapi/server.go`.
- Adapt `backend-go/internal/store/store.go` to satisfy the shared contract while preserving existing MySQL semantics.
- Add `ACCOUNT_STORE` configuration with a MySQL default and conditional `DATABASE_URL` validation in `backend-go/internal/config/config.go`; update `backend-go/internal/config/config_test.go`.
- Add the factory that initializes exactly one selected runtime adapter; update `backend-go/cmd/advisor/main.go` to use the interface for account access, readiness, cleanup, and shutdown.
- Keep the existing MySQL integration tests passing and verify MySQL selection preserves current behavior.

### ✓ Step 2: Implement Firestore account storage semantics
Selecting Firestore provides the same runtime account behavior through a server-side Firestore adapter.
- Add the official Go Firestore client dependency and implement the adapter in `backend-go/internal/firestore`.
- Persist only keyed subject/token hashes and required account, session, and per-UTC-month usage metadata.
- Use Firestore transactions for capped usage increments and refunds; preserve consent withdrawal, session expiry/revocation, and throttled sliding renewal behavior.
- Implement retry-safe, bounded deletion for subject erasure and retention cleanup; check session expiry during authentication regardless of cleanup timing.
- Add emulator-backed tests for lifecycle behavior, concurrent cap enforcement, erasure retries/batching, and cleanup.

### ✓ Step 3: Expose runtime selection in deployment and operator guidance
Operators can configure one API account backend and understand how it relates to the unchanged MySQL corpus-sync path.
- Update `docker-compose.yml` and `.env.example` with runtime-store selection and Firestore project/emulator settings; retain MySQL configuration for the Python backend-sync job.
- Update `backend-go/README.md` with the MySQL and Firestore choices, ADC/workload identity requirements, emulator use, and the fact that switching providers does not migrate account records.
- Verify configuration and deployment examples select one API runtime store, keep backend-sync MySQL-based, and pass the Go test suite plus Firestore emulator integration tests.