//go:build integration

package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/corpus"
	"github.com/gaamtachi/advisor/internal/flows"
	"github.com/gaamtachi/advisor/internal/httpapi"
	"github.com/gaamtachi/advisor/internal/llm"
	"github.com/gaamtachi/advisor/internal/search"
	"github.com/gaamtachi/advisor/internal/store"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestAdvisorAskStackInProcess(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	var logs bytes.Buffer
	log := slog.New(slog.NewTextHandler(&logs, nil))

	dsn := testkit.StartMySQL(t)
	host, grpcPort, httpPort := testkit.StartQdrant(t)
	stub := testkit.NewOpenAIStub(t, []float32{1, 0, 0},
		`{"standalone":"persistent headache care","queries":[],"keywords":"persistent headache care","kind":"OTHER"}`,
		`{"analysis":[{"question":"What should I do about a persistent headache?","solution":"Follow clinical guidance."}],"answer":"Persistent headache care should follow clinical guidance.","used":[1]}`,
		`{"standalone":"unmatched question","queries":[],"keywords":"unmatched question","kind":"OTHER"}`,
	)
	corpusSource := `---
title: Headache care guide
version: 2025
language: en
---
Persistent headache care should follow clinical guidance.
`
	corpusDirectory := t.TempDir()
	if err := os.WriteFile(filepath.Join(corpusDirectory, "headache-guide.md"), []byte(corpusSource), 0o600); err != nil {
		t.Fatalf("write curated corpus fixture: %v", err)
	}
	testkit.RunPythonBackendSync(
		t, dsn, host, httpPort, grpcPort, "advisor-stack-smoke", corpusDirectory, stub.BaseURL(),
	)

	db, err := store.Open(ctx, dsn, time.Hour, 5)
	if err != nil {
		t.Fatalf("open MySQL store: %v", err)
	}
	t.Cleanup(func() {
		if err := db.Close(); err != nil {
			t.Errorf("close MySQL store: %v", err)
		}
	})
	index, err := search.New(search.Config{Host: host, Port: grpcPort, Collection: "advisor-stack-smoke"})
	if err != nil {
		t.Fatalf("create Qdrant index: %v", err)
	}
	t.Cleanup(func() {
		if err := index.Close(); err != nil {
			t.Errorf("close Qdrant index: %v", err)
		}
	})
	modelCfg := &config.Config{
		ChatBaseURL: stub.BaseURL(), ChatAPIKey: "dummy-chat-key", ChatModel: "mock-chat",
		EmbedBaseURL: stub.BaseURL(), EmbedAPIKey: "dummy-embed-key", EmbedModel: "mock-embed",
		EmbedDim: 3, EmbedSendDimensions: true, EmbedInputTypeMode: "field",
		RetrieveK: 5, RerankTopN: 1,
		AdvisorTimeout: 15 * time.Second, SessionTTL: time.Hour, AdvisorMonthCap: 5,
	}
	g, _, queryService, rewriteService, embedService, _, err := llm.BuildModels(ctx, modelCfg)
	if err != nil {
		t.Fatalf("create model client: %v", err)
	}
	pipeline := &advisor.Pipeline{
		Embed: embedService, Search: index, Rewrite: rewriteService, Generate: queryService, Log: log,
		RetrieveK: modelCfg.RetrieveK, TopN: modelCfg.RerankTopN,
	}
	asker := flows.Define(g, pipeline)
	identityKey := []byte(strings.Repeat("k", 32))
	api := httpapi.New(httpapi.Options{
		Accounts: db, Asker: asker, Google: stackIdentityVerifier{}, SubjectKey: identityKey,
		SessionTTL: modelCfg.SessionTTL, AskTimeout: modelCfg.AdvisorTimeout,
		RateAuth: 100, RateAdvisor: 100, RateIdentity: 100, Log: log,
	})
	server := httptest.NewServer(api.Handler())
	t.Cleanup(server.Close)

	doc, err := corpus.Parse(corpusSource)
	if err != nil {
		t.Fatalf("parse Python-synced guideline: %v", err)
	}

	status, body := sendJSON(t, server.Client(), http.MethodPost, server.URL+"/v1/auth/google", "", map[string]any{
		"idToken": "integration-id-token",
	})
	if status != http.StatusOK {
		t.Fatalf("sign-in status = %d, body %s; want 200", status, body)
	}
	var session struct {
		Token string `json:"sessionToken"`
	}
	if err := json.Unmarshal(body, &session); err != nil || session.Token == "" {
		t.Fatalf("decode sign-in response (%s): %v", body, err)
	}

	status, body = sendJSON(t, server.Client(), http.MethodPut, server.URL+"/v1/advisor/consent", session.Token, map[string]any{"granted": true})
	if status != http.StatusNoContent {
		t.Fatalf("grant consent status = %d, body %s; want 204", status, body)
	}

	status, body = sendJSON(t, server.Client(), http.MethodPost, server.URL+"/v1/advisor/ask", session.Token, map[string]any{
		"schema":   1,
		"question": "What should I do about a persistent headache?",
		"summary":  map[string]any{"language": "en"},
	})
	if status != http.StatusOK {
		t.Fatalf("ask status = %d, body %s; want 200; logs: %s", status, body, logs.String())
	}
	var answer advisor.AskOutput
	if err := json.Unmarshal(body, &answer); err != nil {
		t.Fatalf("decode answer (%s): %v", body, err)
	}
	if answer.Answer != "Persistent headache care should follow clinical guidance." {
		t.Fatalf("answer = %q", answer.Answer)
	}
	if len(answer.Citations) != 1 || answer.Citations[0].Title != "Headache care guide" || answer.Citations[0].Version != "2025" {
		t.Fatalf("citations = %+v, want the seeded guideline", answer.Citations)
	}
	subject := auth.Subject(identityKey, "google", "stack-test-user")
	if got := usageCount(t, ctx, db, subject); got != 1 {
		t.Fatalf("persisted usage after successful ask = %d, want 1", got)
	}

	testkit.RunPythonDeleteDocument(t, host, httpPort, grpcPort, "advisor-stack-smoke", doc.ID, 3)
	status, body = sendJSON(t, server.Client(), http.MethodPost, server.URL+"/v1/advisor/ask", session.Token, map[string]any{
		"schema":   1,
		"question": "An unmatched question",
		"summary":  map[string]any{"language": "en"},
	})
	if status != http.StatusOK {
		t.Fatalf("no-evidence ask status = %d, body %s; want 200; logs: %s", status, body, logs.String())
	}
	var noEvidence advisor.AskOutput
	if err := json.Unmarshal(body, &noEvidence); err != nil {
		t.Fatalf("decode no-evidence response (%s): %v", body, err)
	}
	if noEvidence.Answer != advisor.NoEvidenceResponse("en").Answer || len(noEvidence.Citations) != 0 {
		t.Fatalf("no-evidence response = %+v, want fixed deferral without citations", noEvidence)
	}
	if got := usageCount(t, ctx, db, subject); got != 2 {
		t.Fatalf("persisted usage after no-evidence ask = %d, want 2", got)
	}
}

type stackIdentityVerifier struct{}

func (stackIdentityVerifier) Verify(_ context.Context, token, _ string) (string, error) {
	if token != "integration-id-token" {
		return "", auth.ErrInvalidToken
	}
	return "stack-test-user", nil
}

func sendJSON(t *testing.T, client *http.Client, method, url, token string, value any) (int, []byte) {
	t.Helper()
	payload, err := json.Marshal(value)
	if err != nil {
		t.Fatalf("marshal request: %v", err)
	}
	req, err := http.NewRequest(method, url, strings.NewReader(string(payload)))
	if err != nil {
		t.Fatalf("create request: %v", err)
	}
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := client.Do(req)
	if err != nil {
		t.Fatalf("send %s request to %s: %v", method, url, err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatalf("read response: %v", err)
	}
	return resp.StatusCode, body
}

func usageCount(t *testing.T, ctx context.Context, db *store.Store, subject []byte) int {
	t.Helper()
	now := time.Now().UTC()
	month := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC)
	var count int
	err := db.DB().QueryRowContext(ctx, `SELECT question_count FROM advisor_usage WHERE subject_hash = ? AND month = ?`, subject, month).Scan(&count)
	if err != nil && err != sql.ErrNoRows {
		t.Fatalf("query persisted usage: %v", err)
	}
	if err == sql.ErrNoRows {
		return 0
	}
	return count
}
