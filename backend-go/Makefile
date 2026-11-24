.PHONY: tidy test run initdb migrate ingest seed up down build logs pubmed ingest-pubmed crawl books ingest-books
tidy:    ; go mod tidy
test:    ; go vet ./... && go test ./...
up:      ; docker compose -f deploy/docker-compose.yml up -d --wait
down:    ; docker compose -f deploy/docker-compose.yml down
build:   ; docker compose -f deploy/docker-compose.yml build
logs:    ; docker compose -f deploy/docker-compose.yml logs -f app
initdb:  ; go run ./cmd/advisor initdb
migrate: ; go run ./cmd/advisor migrate
ingest:  ; go run ./cmd/advisor ingest ./corpus-sample
seed-check: ; go run ./cmd/seedcheck   # dry run in memory: no database or keys needed
seed:    ; go run ./cmd/advisor seed   # built-in starter knowledge (internal/seed/content)
run:     ; go run ./cmd/advisor serve
pubmed:        ; go run ./cmd/advisor pubmed ./corpus-pubmed
ingest-pubmed: ; go run ./cmd/advisor ingest ./corpus-pubmed   # only after a clinician reviewed ./corpus-pubmed
books:        ; python3 tool/book2corpus.py --manifest-dir corpus-books/manifests --out corpus-books
ingest-books: ; go run ./cmd/advisor ingest ./corpus-books/en && go run ./cmd/advisor ingest ./corpus-books/vi
crawl:         ; CRAWL_CONTACT=$(CONTACT) go run ./cmd/advisor crawl ./corpus-sample/crawl-urls.txt ./corpus-crawl   # then rewrite by hand into internal/seed/content
discover:      ; CRAWL_CONTACT=$(CONTACT) go run ./cmd/advisor discover $(SITE) ./corpus-sample/discovered-urls.txt   # SITE=https://vinmec.com; lists sitemap pages only, saves no text
