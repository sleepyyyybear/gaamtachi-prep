.PHONY: tidy test run up down build logs pubmed books
COMPOSE = docker compose --env-file .env -f docker-compose.yml
tidy:    ; cd backend-go && go mod tidy
test:    ; cd backend-go && go vet -tags=integration ./... && go test -count=1 -tags=integration ./...
up:      ; $(COMPOSE) up -d --wait
down:    ; $(COMPOSE) down
build:   ; $(COMPOSE) build
logs:    ; $(COMPOSE) logs -f app
run:     ; cd backend-go && go run ./cmd/advisor serve
pubmed:  ; cd backend-go && go run ./cmd/advisor pubmed ./corpus-pubmed
books:   ; cd backend-go && python3 tool/book2corpus.py --manifest-dir corpus-books/manifests --out corpus-books
