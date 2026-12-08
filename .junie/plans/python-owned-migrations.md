---
sessionId: session-261208-094641-98yo
---

# Requirements

### Overview & Goals
Move full MySQL/Qdrant initialization, schema migration, corpus seeding, and updates to `data-pipeline`, using established Python libraries. Compose runs the live backend operation through a dedicated Docker image; the dedicated shell runner invokes the Python CLI directly through `uv`, without Docker. Existing general-purpose pipeline runners remain for their current workflows. The Go advisor remains a consumer of the same schema and Qdrant contract.

### Scope
- **In scope:** MySQL database/account setup; all current app and corpus schema migrations; curated corpus loading and updates; Qdrant collection setup and point synchronization; a dedicated backend-sync CLI mode, Dockerfile, shell runner, and Compose one-shot service.
- **Out of scope:** Changing advisor authentication, retrieval behavior, or content-review policy; changing the existing `data-pipeline/Dockerfile` and `run-in-docker.sh` behavior for ordinary pipeline commands.

### Acceptance Criteria
- Fresh databases and existing databases at the current Goose migration level can be initialized without dropping user or corpus data.
- Python becomes the only runtime owner of schema migration and corpus/index writes; Go no longer has competing `initdb`, `migrate`, `seed`, or `ingest` write paths.
- The Go service continues to read accounts, sessions, corpus records, and hybrid-search results without schema, vector, ID, or payload incompatibilities.
- Seeding is repeatable: unchanged documents are skipped, changed documents replace old chunks/points, and production seed safeguards are preserved.
- The live operation is exposed as a dedicated CLI mode (for example, `backend-sync`); Compose packages it with `data-pipeline/Dockerfile.backend-sync`, while `data-pipeline/run-backend-sync.sh` invokes it directly through `uv` without Docker.

# Technical Design

### Current Implementation
- `backend-go/cmd/advisor/main.go` exposes `initdb`, `migrate`, `seed`, and `ingest`; `backend-go/internal/store/store.go` embeds migrations, and `backend-go/internal/dbinit/dbinit.go` validates MySQL identifiers and scopes application-account grants.
- `backend-go/internal/store/migrations/0001_identity.sql`, `0002_corpus.sql`, and `0003_doc_type.sql` define the current schema. `backend-go/internal/corpus/corpus.go` defines metadata validation, stable IDs, checksums, chunking, and replacement semantics.
- `backend-go/internal/search/qdrant.go` defines the named `dense`/`sparse` vectors, IDF modifier, payload indexes, and payload contract.
- `data-pipeline/pipeline/cli.py` provides an `argparse` subcommand CLI registered as `gamatachi-pipeline` in `data-pipeline/pyproject.toml`. `data-pipeline/Dockerfile` and `run-in-docker.sh` currently package and launch general pipeline commands; `run-in-uv.sh` and `run-in-conda.sh` also invoke the general CLI locally.
- `data-pipeline/pipeline/distributors/sqlite_corpus.py` exports SQLite and uses raw Qdrant HTTP calls; it does not manage MySQL or schema migrations.
- `docker-compose.yml` runs the backend-sync job before the app; `backend-go/Makefile` provides the Compose service commands.

### Key Decisions
- Use SQLAlchemy with a MySQL driver, Alembic as the single schema migration/versioning system, and the official `qdrant-client` for live database/index operations.
- Add a dedicated Python CLI mode for the complete backend sync. Package it with a new `Dockerfile.backend-sync` whose default command selects that mode for Compose; have `run-backend-sync.sh` invoke the CLI directly through `uv`, without Docker. Leave the existing `Dockerfile`, `run-in-docker.sh`, and other general pipeline commands unchanged.
- Treat Go schema and data contracts as compatibility requirements. For Goose-managed databases, verify the recorded Goose version and actual schema before adopting/stamping the Alembic baseline; never replay initial DDL or drop data.
- Keep writes idempotent and retryable. Preserve Go-compatible document/chunk IDs, metadata, embedding model/dimension, checksum behavior, and stale-point deletion.

### Proposed Changes
Add Python database/migration modules and Alembic revisions under `data-pipeline/`, then implement a dedicated CLI command that provisions MySQL, migrates or adopts schema, syncs curated documents/chunks, ensures the hybrid Qdrant collection, and updates points. Use the dedicated shell runner for local/operator execution of that live workflow; configure Compose’s one-shot migration service to build the backend-sync image and complete successfully before the API starts. Keep existing data-preparation commands and their generic Docker image unchanged. Remove or retire Go database/corpus write commands and embedded migration execution while preserving Go runtime reads.

### Architecture Diagram
```mermaid
graph LR
  R[Local sync runner] -->|uv run| C[Python backend-sync CLI]
  D[Backend sync Docker image] -->|Compose one-shot job| C
  C --> S[SQLAlchemy and Alembic]
  S --> M[MySQL schema and corpus]
  C --> Qc[qdrant-client]
  Qc --> Q[Qdrant hybrid collection]
  A[Go advisor service] --> M
  A --> Q
  G[Existing pipeline runner] --> E[General pipeline image]
```

# Testing

### Validation Approach
- Add Python tests for schema migration/adoption, safe initialization, corpus compatibility, repeatable updates, and CLI command wiring.
- Test the dedicated Dockerfile and Compose build/run configuration, plus verify the shell runner invokes the CLI without Docker; run MySQL and Qdrant integration checks where services are available.
- Run Go tests after removing migration/write ownership to verify the advisor continues to read the Python-managed schema and index.

### Key Scenarios
- Fresh MySQL setup creates the app account and Alembic schema; rerunning is safe.
- Existing MySQL at Goose version 3 is schema-validated and adopted without replaying DDL or losing rows.
- Qdrant has the named vectors, configured dimension, sparse IDF configuration, payload indexes, and payload fields expected by `backend-go/internal/search/qdrant.go`.
- Unchanged corpus checksums skip work; changed documents update MySQL and replace stale Qdrant chunks; retry after partial failure converges without duplicates or stale points.
- The backend-sync shell runner invokes the CLI directly, the existing general runner retains its `seed-all` default, and Compose waits for the dedicated Docker job to succeed before starting the Go app.
- Production seed safeguards and secret-safe logging are preserved.

# Delivery Steps

### ✓ Step 1: Add Alembic schema ownership and Goose handoff
Python can create or safely adopt the current MySQL schema through one Alembic migration history.
- Add SQLAlchemy, a MySQL driver, and Alembic dependencies to `data-pipeline/pyproject.toml` and its locked dependency set.
- Add Alembic revisions matching `backend-go/internal/store/migrations/0001_identity.sql`, `0002_corpus.sql`, and `0003_doc_type.sql`.
- Implement fresh-database upgrades and non-destructive adoption that verifies Goose version and actual schema before stamping the baseline.
- Test revision ordering, repeatability, and adoption of valid, mismatched, and partially migrated schema states.

### ✓ Step 2: Implement the Python backend-sync mode
A dedicated CLI mode safely provisions MySQL, migrates schema, and persists Go-compatible corpus records.
- Add SQLAlchemy-backed admin/application connections and database/account setup, preserving identifier validation, least-privilege grants, and secret-safe logging from `backend-go/internal/dbinit/dbinit.go`.
- Implement corpus parsing and writes under `data-pipeline/pipeline/`, matching metadata validation, stable IDs, checksums, chunk semantics, and replacement behavior from `backend-go/internal/corpus/corpus.go`.
- Add a named backend-sync subcommand in `data-pipeline/pipeline/cli.py` to coordinate schema setup and corpus synchronization; preserve configured embedding provider/model semantics and validate dimensions against `EMBED_DIM`.
- Test compatibility writes, unchanged-document skipping, changed content, failure recovery, and production seed gates.

### ✓ Step 3: Add the dedicated Qdrant lifecycle and Docker image
The backend-sync workflow maintains the Go-compatible hybrid index; Compose runs it in a dedicated Docker image.
- Integrate `qdrant-client` for collection validation/setup and point upserts/deletions; match vectors, sparse IDF configuration, dimension, indexes, IDs, and payloads in `backend-go/internal/search/qdrant.go`.
- Add `data-pipeline/Dockerfile.backend-sync` with the backend-sync mode as its default command for Compose; `data-pipeline/run-backend-sync.sh` invokes the local Python CLI directly through `uv`.
- Preserve `data-pipeline/Dockerfile` and `data-pipeline/run-in-docker.sh` for existing generic pipeline work.
- Test Qdrant compatibility, image/runner command selection, required configuration handling, and changed-document retries.

### ✓ Step 4: Transfer Compose ownership and retire Go write paths
Compose runs the dedicated Python backend-sync job successfully before the Go API, with no competing Go migration or corpus writers.
- Update `docker-compose.yml` to build the migration service from `data-pipeline/Dockerfile.backend-sync`, pass database/Qdrant/embedding configuration, and gate app startup on job completion.
- Remove the obsolete `backend-sync` convenience target from `backend-go/Makefile` and route remaining Compose targets to the root Compose file.
- Retire Go `initdb`, `migrate`, `seed`, and `ingest` write execution in `backend-go/cmd/advisor/main.go`; remove Go Goose migration execution from `backend-go/internal/store/store.go` while preserving runtime reads.
- Update affected Go integration tests and verify Compose wiring, Python/Go test suites, and service startup against the Python-managed schema and index.

### ✓ Step 5: Run backend-sync CLI directly from the shell runner
The dedicated shell runner uses the existing local Python environment without requiring Docker; Compose continues using the dedicated Docker image.
- Replace Docker image build/run and container argument assembly in `data-pipeline/run-backend-sync.sh` with direct invocation of `uv run --locked gamatachi-pipeline backend-sync`.
- Update runner tests and documentation to describe the no-Docker local execution path.
- Verify shell syntax, runner command behavior, and relevant Python tests.