package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
	"github.com/gaamtachi/advisor/internal/backupstore"
)

// memAccounts mimics the MySQL store's semantics.
type memAccounts struct {
	mu       sync.Mutex
	sessions map[string][]byte // token hash -> subject
	consent  map[string]bool
	usage    map[string]int
	refunds  map[string]int
	backups  map[string]*memBackup
	cap      int
}

type memBackup struct {
	cursor  uint64
	events  map[string]backupstore.StoredEvent
	ordered []backupstore.StoredEvent
}

func newMem(cap int) *memAccounts {
	return &memAccounts{
		sessions: map[string][]byte{}, consent: map[string]bool{}, usage: map[string]int{}, refunds: map[string]int{},
		backups: map[string]*memBackup{}, cap: cap,
	}
}

func (m *memAccounts) CreateSession(_ context.Context, h, s []byte, _ string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.sessions[string(h)] = s
	return nil
}
func (m *memAccounts) LookupSession(_ context.Context, h []byte) ([]byte, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	s, ok := m.sessions[string(h)]
	return s, ok, nil
}
func (m *memAccounts) RevokeSession(_ context.Context, h []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.sessions, string(h))
	return nil
}
func (m *memAccounts) SetConsent(_ context.Context, s []byte, g bool) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.consent[string(s)] = g
	return nil
}
func (m *memAccounts) HasConsent(_ context.Context, s []byte) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.consent[string(s)], nil
}
func (m *memAccounts) EraseSubject(_ context.Context, s []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.consent, string(s))
	delete(m.usage, string(s))
	delete(m.backups, string(s))
	for h, subj := range m.sessions {
		if string(subj) == string(s) {
			delete(m.sessions, h)
		}
	}
	return nil
}
func (m *memAccounts) PushBackupEvents(_ context.Context, subject []byte, events []backupstore.Event) (backupstore.PushResult, error) {
	normalized, err := backupstore.NormalizeEvents(events)
	if err != nil {
		return backupstore.PushResult{}, err
	}
	if len(normalized) == 0 {
		return backupstore.PushResult{}, nil
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	key := string(subject)
	backup := m.backups[key]
	if backup == nil {
		backup = &memBackup{events: map[string]backupstore.StoredEvent{}}
		m.backups[key] = backup
	}
	result := backupstore.PushResult{}
	newEvents := make([]backupstore.Event, 0, len(normalized))
	queued := make(map[string]bool, len(normalized))
	for _, event := range normalized {
		if previous, exists := backup.events[event.ID]; exists {
			if !bytes.Equal(previous.Payload, event.Payload) {
				return backupstore.PushResult{}, backupstore.ErrEventConflict
			}
			result.Duplicates++
			continue
		}
		if queued[event.ID] {
			result.Duplicates++
			continue
		}
		queued[event.ID] = true
		newEvents = append(newEvents, event)
	}
	for _, event := range newEvents {
		backup.cursor++
		stored := backupstore.StoredEvent{ID: event.ID, Payload: event.Payload, Cursor: backup.cursor}
		backup.events[event.ID] = stored
		backup.ordered = append(backup.ordered, stored)
		result.Accepted++
	}
	return result, nil
}
func (m *memAccounts) PullBackupEvents(_ context.Context, subject []byte, after uint64, limit int) (backupstore.Page, error) {
	if limit < 1 || limit > backupstore.MaxEventsPerBatch {
		return backupstore.Page{}, backupstore.ErrInvalidPageLimit
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	page := backupstore.Page{NextCursor: after}
	if backup := m.backups[string(subject)]; backup != nil {
		for _, event := range backup.ordered {
			if event.Cursor <= after {
				continue
			}
			if len(page.Events) == limit {
				page.HasMore = true
				break
			}
			page.Events = append(page.Events, event)
			page.NextCursor = event.Cursor
		}
	}
	return page, nil
}
func (m *memAccounts) TakeUsage(_ context.Context, s []byte) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.usage[string(s)] >= m.cap {
		return false, nil
	}
	m.usage[string(s)]++
	return true, nil
}
func (m *memAccounts) Usage(_ context.Context, s []byte) (int, int, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.usage[string(s)], m.cap, nil
}
func (m *memAccounts) RefundUsage(_ context.Context, s []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.refunds[string(s)]++
	if m.usage[string(s)] > 0 {
		m.usage[string(s)]--
	}
	return nil
}

type fakeVerifier struct{ sub string }

func (f fakeVerifier) Verify(_ context.Context, tok, nonce string) (string, error) {
	if tok != "good" {
		return "", auth.ErrInvalidToken
	}
	if nonce != "" && nonce != "n1" {
		return "", auth.ErrInvalidToken
	}
	return f.sub, nil
}

type fakeAsker struct {
	out     advisor.AskOutput
	err     error
	got     advisor.AskInput
	calls   int
	started chan struct{}
	release chan struct{}
}

type fakeClassifier struct {
	category  advisor.Category
	err       error
	calls     int
	questions []string
}

func (f *fakeClassifier) Classify(_ context.Context, question string) (advisor.Category, error) {
	f.calls++
	f.questions = append(f.questions, question)
	return f.category, f.err
}

func (f *fakeAsker) Ask(ctx context.Context, in advisor.AskInput) (advisor.AskOutput, error) {
	f.calls++
	f.got = in
	if f.started != nil {
		close(f.started)
		if f.release != nil {
			<-f.release
			return f.out, f.err
		}
		<-ctx.Done()
		return f.out, ctx.Err()
	}
	return f.out, f.err
}

type disconnectWriter struct {
	ctx                context.Context
	header             http.Header
	body               bytes.Buffer
	status             int
	writesAfterCancel  int
	flushesAfterCancel int
}

func (w *disconnectWriter) Header() http.Header {
	if w.header == nil {
		w.header = make(http.Header)
	}
	return w.header
}

func (w *disconnectWriter) WriteHeader(status int) { w.status = status }

func (w *disconnectWriter) Write(p []byte) (int, error) {
	if w.ctx.Err() != nil {
		w.writesAfterCancel++
		return 0, io.ErrClosedPipe
	}
	return w.body.Write(p)
}

func (w *disconnectWriter) FlushError() error {
	if w.ctx.Err() != nil {
		w.flushesAfterCancel++
		return io.ErrClosedPipe
	}
	return nil
}

type env struct {
	srv        *httptest.Server
	acc        *memAccounts
	asker      *fakeAsker
	classifier *fakeClassifier
	logs       *bytes.Buffer
	now        *time.Time
}

func setup(t *testing.T, cap int) *env {
	return setupWithClassifier(t, cap, nil)
}

func setupWithClassifier(t *testing.T, cap int, classifier *fakeClassifier) *env {
	t.Helper()
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "clinics.signed.json"), []byte(`{"keyId":"k"}`), 0o600)
	e := &env{acc: newMem(cap), classifier: classifier, logs: &bytes.Buffer{}}
	e.asker = &fakeAsker{out: advisor.AskOutput{Answer: "ok", Citations: []advisor.Citation{{Title: "T", Version: "1"}}}}
	now := time.Now()
	e.now = &now
	var classifierOption advisor.Classifier
	if classifier != nil {
		classifierOption = classifier
	}
	s := New(Options{
		Accounts: e.acc, Asker: e.asker, Classifier: classifierOption, Google: fakeVerifier{"g-sub-SECRET"}, Apple: fakeVerifier{"a-sub"},
		SubjectKey: bytes.Repeat([]byte{1}, 32), SessionTTL: 30 * 24 * time.Hour, AskTimeout: time.Second,
		SignedDir: dir, RateAuth: 100, RateAdvisor: 100, RateIdentity: 100,
		Log: slog.New(slog.NewTextHandler(e.logs, nil)), Now: func() time.Time { return *e.now },
	})
	e.srv = httptest.NewServer(s.Handler())
	t.Cleanup(e.srv.Close)
	return e
}

func (e *env) do(t *testing.T, method, path, token string, body any) (int, []byte) {
	t.Helper()
	var rd *bytes.Reader
	if s, ok := body.(string); ok {
		rd = bytes.NewReader([]byte(s))
	} else {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, e.srv.URL+path, rd)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var buf bytes.Buffer
	_, _ = buf.ReadFrom(resp.Body)
	return resp.StatusCode, buf.Bytes()
}

func (e *env) login(t *testing.T) string {
	t.Helper()
	code, b := e.do(t, "POST", "/v1/auth/google", "", map[string]string{"idToken": "good", "nonce": "n1"})
	if code != 200 {
		t.Fatalf("login %d", code)
	}
	var s struct {
		SessionToken string `json:"sessionToken"`
		ExpiresIn    int    `json:"expiresIn"`
	}
	_ = json.Unmarshal(b, &s)
	if !strings.HasPrefix(s.SessionToken, "gs1.") || s.ExpiresIn != 30*24*3600 {
		t.Fatalf("bad session %+v", s)
	}
	return s.SessionToken
}

func askBodyOK() map[string]any {
	return map[string]any{"schema": 1, "question": "Tác dụng phụ của PrEP?",
		"conversation": []map[string]string{{"question": "I missed a dose?", "answer": "Check your regimen guidance."}},
		"summary":      map[string]any{"streak": 3, "regimen": "daily", "language": "vi", "extra": "dropped"}}
}

func TestSignInThenConsentThenAsk(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)

	if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 403 {
		t.Fatalf("before consent want 403, got %d", code)
	}
	if code, _ := e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true}); code != 204 {
		t.Fatalf("consent %d", code)
	}
	code, b := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK())
	if code != 200 || !strings.Contains(string(b), `"citations"`) {
		t.Fatalf("ask %d %s", code, b)
	}
	if e.asker.got.Language != "vi" || e.asker.got.Streak != 3 || e.asker.got.Regimen != "daily" {
		t.Fatalf("summary not passed: %+v", e.asker.got)
	}
	if len(e.asker.got.Conversation) != 1 || e.asker.got.Conversation[0].Question != "I missed a dose?" || e.asker.got.Conversation[0].Answer != "Check your regimen guidance." {
		t.Fatalf("conversation not passed: %+v", e.asker.got.Conversation)
	}

	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": false})
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 403 {
		t.Fatalf("after withdrawal want 403, got %d", code)
	}
}

func TestAuthFailures(t *testing.T) {
	e := setup(t, 30)
	if code, _ := e.do(t, "POST", "/v1/auth/google", "", map[string]string{"idToken": "bad"}); code != 401 {
		t.Fatalf("bad provider token want 401, got %d", code)
	}
	if code, _ := e.do(t, "POST", "/v1/auth/google", "", map[string]string{"idToken": "good", "nonce": "wrong"}); code != 401 {
		t.Fatalf("bad nonce want 401, got %d", code)
	}
	if code, _ := e.do(t, "POST", "/v1/auth/google", "", map[string]string{"idToken": "good", "surprise": "x"}); code != 400 {
		t.Fatalf("unknown field want 400, got %d", code)
	}
	for name, tok := range map[string]string{"none": "", "provider token": "eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxIn0.c2ln", "unknown gs1": "gs1." + strings.Repeat("a", 43)} {
		if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 401 {
			t.Errorf("%s: want 401, got %d", name, code)
		}
	}
}

func TestBackupEventEndpointsAuthenticateIsolateAndPaginate(t *testing.T) {
	e := setup(t, 30)
	const basePath = "/v1/advisor/backup/events"
	if code, _ := e.do(t, http.MethodPut, basePath, "", map[string]any{"events": []json.RawMessage{}}); code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated upload status = %d, want 401", code)
	}
	if code, _ := e.do(t, http.MethodGet, basePath, "", ""); code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated pull status = %d, want 401", code)
	}
	token := e.login(t)
	subject, ok, err := e.acc.LookupSession(context.Background(), auth.HashToken(token))
	if err != nil || !ok {
		t.Fatalf("lookup first test subject = (%t, %v)", ok, err)
	}
	{
		code, body := e.do(t, http.MethodGet, basePath, token, "")
		var emptyPage backupEventPageResponse
		if code != http.StatusOK || json.Unmarshal(body, &emptyPage) != nil || len(emptyPage.Events) != 0 || emptyPage.HasMore {
			t.Fatalf("initial pull = (%d, %s), want successful empty page", code, body)
		}
	}

	events := []json.RawMessage{
		json.RawMessage(`{"id":"event-1","payload":"privateBackupPayload"}`),
		json.RawMessage(`{"id":"event-2","payload":"second"}`),
	}
	code, body := e.do(t, http.MethodPut, basePath, token, map[string]any{"events": events})
	var pushed backupEventPushResponse
	if code != http.StatusOK || json.Unmarshal(body, &pushed) != nil || pushed.Accepted != 2 || pushed.Duplicates != 0 {
		t.Fatalf("first upload = (%d, %s), want two accepted events", code, body)
	}
	code, body = e.do(t, http.MethodPut, basePath, token, map[string]any{"events": events})
	if code != http.StatusOK || json.Unmarshal(body, &pushed) != nil || pushed.Accepted != 0 || pushed.Duplicates != 2 {
		t.Fatalf("retry upload = (%d, %s), want two duplicates", code, body)
	}

	code, body = e.do(t, http.MethodGet, basePath+"?limit=1", token, "")
	var firstPage backupEventPageResponse
	if code != http.StatusOK || json.Unmarshal(body, &firstPage) != nil || len(firstPage.Events) != 1 || !firstPage.HasMore {
		t.Fatalf("first pull page = (%d, %s), want one event and hasMore", code, body)
	}
	var firstEvent struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(firstPage.Events[0], &firstEvent); err != nil || firstEvent.ID != "event-1" {
		t.Fatalf("first page event = %s, %v, want event-1", firstPage.Events[0], err)
	}
	if firstPage.NextCursor == "1" {
		t.Fatal("nextCursor exposed a numeric cursor instead of an opaque token")
	}
	if code, _ := e.do(t, http.MethodGet, basePath+"?limit=33", token, ""); code != http.StatusBadRequest {
		t.Fatalf("oversized pull limit status = %d, want 400", code)
	}
	if code, _ := e.do(t, http.MethodGet, basePath+"?after=invalid", token, ""); code != http.StatusBadRequest {
		t.Fatalf("invalid cursor status = %d, want 400", code)
	}
	code, body = e.do(t, http.MethodGet, basePath+"?after="+firstPage.NextCursor+"&limit=1", token, "")
	var secondPage backupEventPageResponse
	if code != http.StatusOK || json.Unmarshal(body, &secondPage) != nil || len(secondPage.Events) != 1 || secondPage.HasMore {
		t.Fatalf("second pull page = (%d, %s), want final event", code, body)
	}
	var secondEvent struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(secondPage.Events[0], &secondEvent); err != nil || secondEvent.ID != "event-2" {
		t.Fatalf("second page event = %s, %v, want event-2", secondPage.Events[0], err)
	}

	code, _ = e.do(t, http.MethodPut, basePath, token, map[string]any{"events": []json.RawMessage{
		json.RawMessage(`{"id":"event-3","payload":"must rollback"}`),
		json.RawMessage(`{"id":"event-1","payload":"conflicting"}`),
	}})
	if code != http.StatusConflict {
		t.Fatalf("conflicting upload status = %d, want 409", code)
	}
	code, body = e.do(t, http.MethodGet, basePath+"?after="+secondPage.NextCursor, token, "")
	var emptyPage backupEventPageResponse
	if code != http.StatusOK || json.Unmarshal(body, &emptyPage) != nil || len(emptyPage.Events) != 0 {
		t.Fatalf("pull after conflicting batch = (%d, %s), want empty page", code, body)
	}

	otherToken, otherHash, err := auth.NewToken()
	if err != nil {
		t.Fatalf("create second device token: %v", err)
	}
	otherSubject := []byte("second-device-subject")
	if err := e.acc.CreateSession(context.Background(), otherHash, otherSubject, "google"); err != nil {
		t.Fatalf("create second device session: %v", err)
	}
	code, _ = e.do(t, http.MethodGet, basePath+"?after="+firstPage.NextCursor, otherToken, "")
	if code != http.StatusBadRequest {
		t.Fatalf("cross-subject cursor status = %d, want 400", code)
	}
	code, body = e.do(t, http.MethodPut, basePath, otherToken, map[string]any{"events": []json.RawMessage{
		json.RawMessage(`{"id":"event-1","payload":"different account"}`),
	}})
	if code != http.StatusOK || json.Unmarshal(body, &pushed) != nil || pushed.Accepted != 1 {
		t.Fatalf("second account upload = (%d, %s), want isolated accepted event", code, body)
	}
	code, body = e.do(t, http.MethodGet, basePath, otherToken, "")
	var otherPageResponse backupEventPageResponse
	if code != http.StatusOK || json.Unmarshal(body, &otherPageResponse) != nil || len(otherPageResponse.Events) != 1 {
		t.Fatalf("second account pull = (%d, %s), want only its own event", code, body)
	}
	var isolatedEvent struct {
		ID      string `json:"id"`
		Payload string `json:"payload"`
	}
	if err := json.Unmarshal(otherPageResponse.Events[0], &isolatedEvent); err != nil || isolatedEvent.ID != "event-1" || isolatedEvent.Payload != "different account" {
		t.Fatalf("second account event = %+v, %v, want isolated payload", isolatedEvent, err)
	}
	otherPage, err := e.acc.PullBackupEvents(context.Background(), otherSubject, 0, 10)
	if err != nil || len(otherPage.Events) != 1 || otherPage.Events[0].ID != "event-1" {
		t.Fatalf("second account backup = (%+v, %v), want its own event", otherPage.Events, err)
	}

	if code, _ := e.do(t, http.MethodDelete, "/v1/advisor/data", token, ""); code != http.StatusNoContent {
		t.Fatalf("erase status = %d, want 204", code)
	}
	remaining, err := e.acc.PullBackupEvents(context.Background(), subject, 0, 10)
	if err != nil || len(remaining.Events) != 0 {
		t.Fatalf("backup after account erasure = (%d, %v), want none", len(remaining.Events), err)
	}
	if strings.Contains(e.logs.String(), "privateBackupPayload") {
		t.Fatal("backup payload appeared in server logs")
	}
	if !strings.Contains(e.logs.String(), "byte_count") || !strings.Contains(e.logs.String(), "event_count") {
		t.Fatal("backup aggregate byte/event counts were not logged")
	}
}

func TestBackupEventEndpointsEnforceIndependentBatchLimits(t *testing.T) {
	e := setup(t, 30)
	token := e.login(t)
	const basePath = "/v1/advisor/backup/events"
	largeButValid := json.RawMessage(`{"id":"large-valid","payload":"` + strings.Repeat("x", 20<<10) + `"}`)
	if code, body := e.do(t, http.MethodPut, basePath, token, map[string]any{"events": []json.RawMessage{largeButValid}}); code != http.StatusOK {
		t.Fatalf("valid >16KiB upload status = %d (%s), want 200", code, body)
	}
	tooMany := make([]json.RawMessage, backupstore.MaxEventsPerBatch+1)
	for i := range tooMany {
		tooMany[i] = json.RawMessage(`{"id":"repeat"}`)
	}
	if code, _ := e.do(t, http.MethodPut, basePath, token, map[string]any{"events": tooMany}); code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversized event count status = %d, want 413", code)
	}
	tooLargeEvent := json.RawMessage(`{"id":"too-large","payload":"` + strings.Repeat("x", backupstore.MaxEventPayloadBytes) + `"}`)
	if code, _ := e.do(t, http.MethodPut, basePath, token, map[string]any{"events": []json.RawMessage{tooLargeEvent}}); code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversized event status = %d, want 413", code)
	}
	if code, _ := e.do(t, http.MethodPut, basePath, token, strings.Repeat(" ", backupstore.MaxBackupBodyBytes+1)); code != http.StatusRequestEntityTooLarge {
		t.Fatalf("oversized request body status = %d, want 413", code)
	}
	if code, _ := e.do(t, http.MethodPut, basePath, token, map[string]any{"events": []json.RawMessage{json.RawMessage(`{"type":"missing-id"}`)}}); code != http.StatusBadRequest {
		t.Fatalf("missing event ID status = %d, want 400", code)
	}
}

func TestLogoutRevokes(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	if code, _ := e.do(t, "POST", "/v1/auth/logout", tok, ""); code != 204 {
		t.Fatalf("logout %d", code)
	}
	if code, _ := e.do(t, "POST", "/v1/auth/logout", tok, ""); code != 401 {
		t.Fatalf("second logout want 401, got %d", code)
	}
}

func TestNonMedicalRoutesBypassUsageAndMatchJSONAndSSE(t *testing.T) {
	categories := []advisor.Category{
		advisor.CategoryGreeting, advisor.CategoryCasualChat, advisor.CategoryProfanity,
		advisor.CategoryPromptAttack, advisor.CategoryAppHelp,
	}
	for _, category := range categories {
		for _, endpoint := range []struct {
			name string
			path string
		}{
			{name: "json", path: "/v1/advisor/ask"},
			{name: "sse", path: "/v1/advisor/ask/stream"},
		} {
			t.Run(string(category)+"/"+endpoint.name, func(t *testing.T) {
				classifier := &fakeClassifier{category: category}
				e := setupWithClassifier(t, 0, classifier)
				token := e.login(t)
				e.do(t, "PUT", "/v1/advisor/consent", token, map[string]bool{"granted": true})
				code, body := e.do(t, "POST", endpoint.path, token, askBodyOK())
				if code != http.StatusOK {
					t.Fatalf("route status = %d, body=%s", code, body)
				}
				var got advisor.AskOutput
				if endpoint.name == "sse" {
					got = decodeAnswerFrame(t, body)
				} else if err := json.Unmarshal(body, &got); err != nil {
					t.Fatalf("decode response: %v", err)
				}
				want, ok := advisor.NonMedicalResponse(category, "vi")
				if !ok || got.Route != want.Route || got.Topic != want.Topic || got.Answer != want.Answer || len(got.Citations) != 0 {
					t.Fatalf("response = %+v, want %+v", got, want)
				}
				if strings.Contains(string(body), `"usage"`) {
					t.Fatalf("nonmedical route returned usage counters: %s", body)
				}
				if classifier.calls != 1 || classifier.questions[0] != askBodyOK()["question"] {
					t.Fatalf("classifier calls/questions = %d/%q", classifier.calls, classifier.questions)
				}
				if e.asker.calls != 0 || len(e.acc.usage) != 0 {
					t.Fatalf("nonmedical route invoked asker or charged usage: calls=%d usage=%v", e.asker.calls, e.acc.usage)
				}
			})
		}
	}
}

func TestSuicidalIntentRoutesThroughAskerWithClassification(t *testing.T) {
	for _, endpoint := range []struct {
		name string
		path string
	}{
		{name: "json", path: "/v1/advisor/ask"},
		{name: "sse", path: "/v1/advisor/ask/stream"},
	} {
		t.Run(endpoint.name, func(t *testing.T) {
			classifier := &fakeClassifier{category: advisor.CategorySuicidalIntent}
			e := setupWithClassifier(t, 2, classifier)
			token := e.login(t)
			e.do(t, "PUT", "/v1/advisor/consent", token, map[string]bool{"granted": true})
			code, body := e.do(t, "POST", endpoint.path, token, askBodyOK())
			if code != http.StatusOK {
				t.Fatalf("route status = %d, body=%s", code, body)
			}
			var got advisor.AskOutput
			if endpoint.name == "sse" {
				got = decodeAnswerFrame(t, body)
			} else if err := json.Unmarshal(body, &got); err != nil {
				t.Fatalf("decode response: %v", err)
			}
			if got.Route != advisor.RouteHelp || got.Topic != "crisis" || got.Answer != "ok" {
				t.Fatalf("response = %+v, want generated crisis answer", got)
			}
			if e.asker.calls != 1 || e.asker.got.Classification != advisor.CategorySuicidalIntent {
				t.Fatalf("asker calls/classification = %d/%q", e.asker.calls, e.asker.got.Classification)
			}
			usage := 0
			for _, count := range e.acc.usage {
				usage += count
			}
			if usage != 1 {
				t.Fatalf("usage = %v, want one charged request", e.acc.usage)
			}
		})
	}
}

func TestMedicalRouteChargesAndUsesAskerForJSONAndSSE(t *testing.T) {
	classifier := &fakeClassifier{category: advisor.CategoryMedical}
	e := setupWithClassifier(t, 2, classifier)
	token := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", token, map[string]bool{"granted": true})
	for _, endpoint := range []struct {
		name string
		path string
	}{
		{name: "json", path: "/v1/advisor/ask"},
		{name: "sse", path: "/v1/advisor/ask/stream"},
	} {
		code, body := e.do(t, "POST", endpoint.path, token, askBodyOK())
		if code != http.StatusOK {
			t.Fatalf("%s status = %d, body=%s", endpoint.name, code, body)
		}
		var got advisor.AskOutput
		if endpoint.name == "sse" {
			got = decodeAnswerFrame(t, body)
		} else if err := json.Unmarshal(body, &got); err != nil {
			t.Fatalf("decode response: %v", err)
		}
		if got.Route != advisor.RouteAnswer || got.Answer != "ok" {
			t.Fatalf("%s response = %+v", endpoint.name, got)
		}
		wantUsage := `"usage":{"remaining":1,"total":2}`
		if endpoint.name == "sse" {
			wantUsage = `"usage":{"remaining":0,"total":2}`
		}
		if !strings.Contains(string(body), wantUsage) {
			t.Fatalf("%s usage response missing %s: %s", endpoint.name, wantUsage, body)
		}
	}
	totalUsage := 0
	for _, count := range e.acc.usage {
		totalUsage += count
	}
	if classifier.calls != 2 || e.asker.calls != 2 || totalUsage != 2 {
		t.Fatalf("medical route calls/usage = classifier %d, asker %d, usage %d", classifier.calls, e.asker.calls, totalUsage)
	}
}

func TestClassifierFailuresFailClosedBeforeUsage(t *testing.T) {
	for _, test := range []struct {
		name       string
		category   advisor.Category
		err        error
		wantLogTag string
	}{
		{name: "provider error", category: advisor.CategoryMedical, err: errors.New("provider failure private question"), wantLogTag: "classifier_error"},
		{name: "invalid category", category: advisor.Category("unknown"), wantLogTag: "invalid_category"},
	} {
		t.Run(test.name, func(t *testing.T) {
			classifier := &fakeClassifier{category: test.category, err: test.err}
			e := setupWithClassifier(t, 5, classifier)
			token := e.login(t)
			e.do(t, "PUT", "/v1/advisor/consent", token, map[string]bool{"granted": true})
			for _, path := range []string{"/v1/advisor/ask", "/v1/advisor/ask/stream"} {
				code, body := e.do(t, "POST", path, token, askBodyOK())
				if code != http.StatusServiceUnavailable {
					t.Fatalf("%s failure status = %d, body=%s", path, code, body)
				}
				if strings.Contains(string(body), "private question") {
					t.Fatalf("failure response leaked classifier details: %s", body)
				}
			}
			if e.asker.calls != 0 || len(e.acc.usage) != 0 || classifier.calls != 2 {
				t.Fatalf("failure caused asker/usage or skipped classification: asker=%d usage=%v classifier=%d", e.asker.calls, e.acc.usage, classifier.calls)
			}
			if !strings.Contains(e.logs.String(), test.wantLogTag) || strings.Contains(e.logs.String(), "private question") {
				t.Fatalf("bounded routing diagnostics = %q", e.logs.String())
			}
		})
	}
}

func TestAuthConsentAndRequestThrottlePrecedeClassification(t *testing.T) {
	classifier := &fakeClassifier{category: advisor.CategoryAppHelp}
	e := setupWithClassifier(t, 0, classifier)
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", "", askBodyOK()); code != http.StatusUnauthorized || classifier.calls != 0 {
		t.Fatalf("unauthenticated request status/calls = %d/%d", code, classifier.calls)
	}
	token := e.login(t)
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", token, askBodyOK()); code != http.StatusForbidden || classifier.calls != 0 {
		t.Fatalf("unconsented request status/calls = %d/%d", code, classifier.calls)
	}
	e.do(t, "PUT", "/v1/advisor/consent", token, map[string]bool{"granted": true})
	limited := New(Options{
		Accounts: e.acc, Asker: e.asker, Classifier: classifier, Google: fakeVerifier{"g-sub-SECRET"}, Apple: fakeVerifier{"a-sub"},
		SubjectKey: bytes.Repeat([]byte{1}, 32), SessionTTL: 30 * 24 * time.Hour, AskTimeout: time.Second,
		SignedDir: t.TempDir(), RateAuth: 100, RateAdvisor: 1, RateIdentity: 100,
		Log: slog.New(slog.NewTextHandler(e.logs, nil)), Now: func() time.Time { return *e.now },
	})
	server := httptest.NewServer(limited.Handler())
	defer server.Close()
	for i, want := range []int{http.StatusOK, http.StatusTooManyRequests} {
		request, _ := http.NewRequest(http.MethodPost, server.URL+"/v1/advisor/ask", strings.NewReader(`{"schema":1,"question":"How to use app?","summary":{}}`))
		request.Header.Set("Authorization", "Bearer "+token)
		response, err := http.DefaultClient.Do(request)
		if err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		if response.StatusCode != want {
			t.Fatalf("request %d status = %d, want %d", i, response.StatusCode, want)
		}
	}
	if classifier.calls != 1 || len(e.acc.usage) != 0 {
		t.Fatalf("throttled request reached classifier or charged usage: calls=%d usage=%v", classifier.calls, e.acc.usage)
	}
}

func decodeAnswerFrame(t *testing.T, body []byte) advisor.AskOutput {
	t.Helper()
	text := string(body)
	if !strings.HasPrefix(text, "event: answer\n") {
		t.Fatalf("SSE answer frame missing: %q", text)
	}
	marker := "\ndata: "
	index := strings.Index(text, marker)
	if index < 0 {
		t.Fatalf("SSE data missing: %q", text)
	}
	data := strings.TrimSpace(text[index+len(marker):])
	var output advisor.AskOutput
	if err := json.Unmarshal([]byte(data), &output); err != nil {
		t.Fatalf("decode SSE answer: %v", err)
	}
	return output
}

func TestValidation(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	bad := map[string]any{
		"schema 2":     map[string]any{"schema": 2, "question": "x", "summary": map[string]any{}},
		"no summary":   map[string]any{"schema": 1, "question": "x"},
		"empty":        map[string]any{"schema": 1, "question": "   ", "summary": map[string]any{}},
		"too long":     map[string]any{"schema": 1, "question": strings.Repeat("ả", 501), "summary": map[string]any{}},
		"bad language": map[string]any{"schema": 1, "question": "x", "summary": map[string]any{"language": "fr"}},
		"neg streak":   map[string]any{"schema": 1, "question": "x", "summary": map[string]any{"streak": -1}},
		"too many turns": map[string]any{"schema": 1, "question": "x", "summary": map[string]any{}, "conversation": []map[string]string{
			{"question": "q", "answer": "a"}, {"question": "q", "answer": "a"}, {"question": "q", "answer": "a"},
			{"question": "q", "answer": "a"}, {"question": "q", "answer": "a"}, {"question": "q", "answer": "a"},
		}},
		"long conversation question": map[string]any{"schema": 1, "question": "x", "summary": map[string]any{}, "conversation": []map[string]string{{"question": strings.Repeat("q", 501), "answer": "a"}}},
		"long conversation answer":   map[string]any{"schema": 1, "question": "x", "summary": map[string]any{}, "conversation": []map[string]string{{"question": "q", "answer": strings.Repeat("a", 901)}}},
	}
	for name, b := range bad {
		if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, b); code != 400 {
			t.Errorf("%s: want 400, got %d", name, code)
		}
	}
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, map[string]any{"schema": 1, "question": strings.Repeat("ả", 500), "summary": map[string]any{}}); code != 200 {
		t.Errorf("500 characters must pass, got %d", code)
	}
	if e.asker.calls != 1 {
		t.Errorf("invalid requests must not reach the pipeline (calls=%d)", e.asker.calls)
	}
}

func TestCapAndRefund(t *testing.T) {
	e := setup(t, 2)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})

	e.asker.err = advisor.ErrUnavailable
	for i := 0; i < 5; i++ { // failures on our side never use up the cap
		if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 500 {
			t.Fatalf("want 500, got %d", code)
		}
	}
	e.asker.err = nil
	for i := 0; i < 2; i++ {
		if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 200 {
			t.Fatalf("want 200, got %d", code)
		}
	}
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 429 {
		t.Fatalf("third question want 429, got %d", code)
	}
	calls := e.asker.calls
	e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK())
	if e.asker.calls != calls {
		t.Fatal("over the cap must not call the model")
	}
}

func TestProviderUnavailableUses503AndRefundsUsage(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.err = advisor.ErrProviderUnavailable

	code, body := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK())
	if code != http.StatusServiceUnavailable {
		t.Fatalf("plain endpoint status = %d, want 503", code)
	}
	code, body = e.do(t, "POST", "/v1/advisor/ask/stream", tok, askBodyOK())
	if code != http.StatusOK || !strings.Contains(string(body), "event: error\ndata: {\"status\":503}") {
		t.Fatalf("stream response = %d %s, want a 503 error event", code, body)
	}

	e.acc.mu.Lock()
	defer e.acc.mu.Unlock()
	var used, refunded int
	for _, count := range e.acc.usage {
		used += count
	}
	for _, count := range e.acc.refunds {
		refunded += count
	}
	if used != 0 || refunded != 2 {
		t.Fatalf("usage after provider errors = %d, refunds = %d; want 0 and 2", used, refunded)
	}
}

func TestNoEvidenceReturnsFixedDeferralWithoutCitations(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.err = advisor.ErrNoEvidence
	code, body := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK())
	if code != http.StatusOK || !strings.Contains(string(body), advisor.NoEvidenceResponse("vi").Answer) || !strings.Contains(string(body), `"citations":[]`) {
		t.Fatalf("no-evidence response = %d %s", code, body)
	}
}

func TestWithdrawKeepsUsageEraseResets(t *testing.T) {
	e := setup(t, 1)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK())
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": false})
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 429 {
		t.Fatalf("withdraw+grant must not reset the cap, got %d", code)
	}

	if code, _ := e.do(t, "DELETE", "/v1/advisor/data", tok, ""); code != 204 {
		t.Fatalf("erase %d", code)
	}
	if code, _ := e.do(t, "DELETE", "/v1/advisor/data", tok, ""); code != 401 {
		t.Fatalf("erase also ends sessions, got %d", code)
	}
	if len(e.acc.usage) != 0 || len(e.acc.consent) != 0 || len(e.acc.sessions) != 0 {
		t.Fatal("erase must leave nothing for the subject")
	}
}

func TestRateLimits(t *testing.T) {
	e := setup(t, 30)
	s := New(Options{Accounts: e.acc, Asker: e.asker, Google: fakeVerifier{"s"}, Apple: fakeVerifier{"s"},
		SubjectKey: bytes.Repeat([]byte{1}, 32), AskTimeout: time.Second, SignedDir: t.TempDir(),
		RateAuth: 3, RateAdvisor: 100, RateIdentity: 100, Now: func() time.Time { return *e.now }})
	ts := httptest.NewServer(s.Handler())
	defer ts.Close()
	last := 0
	for i := 0; i < 5; i++ {
		resp, _ := http.Post(ts.URL+"/v1/auth/google", "application/json", strings.NewReader(`{"idToken":"bad"}`))
		last = resp.StatusCode
		resp.Body.Close()
	}
	if last != 429 {
		t.Fatalf("auth limiter: want 429, got %d", last)
	}
}

func TestStaticFiles(t *testing.T) {
	e := setup(t, 30)
	req, _ := http.NewRequest("GET", e.srv.URL+"/v1/clinics.signed.json", nil)
	resp, _ := http.DefaultClient.Do(req)
	etag := resp.Header.Get("ETag")
	resp.Body.Close()
	if resp.StatusCode != 200 || etag == "" || resp.Header.Get("Cache-Control") != "public, max-age=300" {
		t.Fatalf("static: %d etag=%q", resp.StatusCode, etag)
	}
	req.Header.Set("If-None-Match", etag)
	resp, _ = http.DefaultClient.Do(req)
	resp.Body.Close()
	if resp.StatusCode != 304 {
		t.Fatalf("want 304, got %d", resp.StatusCode)
	}
	if code, _ := e.do(t, "GET", "/v1/clinical-config.signed.json", "", ""); code != 404 {
		t.Fatalf("absent file want 404, got %d", code)
	}
}

func TestLogsHoldNoTokenSubjectOrQuestion(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.err = errors.New("boom Tác dụng phụ")
	e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK())
	out := e.logs.String()
	for _, secret := range []string{tok, "g-sub-SECRET", "Tác dụng phụ"} {
		if strings.Contains(out, secret) {
			t.Fatalf("log leaked %q", secret)
		}
	}
	for _, want := range []string{"advisor request failed", "action=advisor_pipeline", "err_types=", "stack_trace="} {
		if !strings.Contains(out, want) {
			t.Errorf("error diagnostics lack %q: %s", want, out)
		}
	}
}

func TestRequestTraceLogsStatusAndReturnsCorrelationID(t *testing.T) {
	e := setup(t, 30)
	resp, err := http.Get(e.srv.URL + "/healthz")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	id := resp.Header.Get("X-Request-ID")
	if resp.StatusCode != http.StatusNoContent || len(id) != 32 {
		t.Fatalf("response status=%d request_id=%q", resp.StatusCode, id)
	}
	for _, want := range []string{"http request", "request_id=" + id, `route="GET /healthz"`, "status=204", "duration_ms="} {
		if !strings.Contains(e.logs.String(), want) {
			t.Errorf("trace log lacks %q: %s", want, e.logs.String())
		}
	}
}

func TestPanicIs500NotCrash(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.err = nil
	s := New(Options{Accounts: e.acc, Asker: panicAsker{}, Google: fakeVerifier{"s"}, Apple: fakeVerifier{"s"},
		SubjectKey: bytes.Repeat([]byte{1}, 32), AskTimeout: time.Second, SignedDir: t.TempDir(), Now: time.Now,
		Log: slog.New(slog.NewTextHandler(e.logs, nil))})
	ts := httptest.NewServer(s.Handler())
	defer ts.Close()
	b, _ := json.Marshal(askBodyOK())
	req, _ := http.NewRequest("POST", ts.URL+"/v1/advisor/ask", bytes.NewReader(b))
	req.Header.Set("Authorization", "Bearer "+tok)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 500 {
		t.Fatalf("want 500, got %d", resp.StatusCode)
	}
	if strings.Contains(e.logs.String(), "question text") {
		t.Fatalf("panic value leaked into logs: %s", e.logs.String())
	}
	for _, want := range []string{"panic in handler", "panic_type=string", "stack_trace=", "recoverer"} {
		if !strings.Contains(e.logs.String(), want) {
			t.Errorf("panic diagnostics lack %q: %s", want, e.logs.String())
		}
	}
}

type panicAsker struct{}

func (panicAsker) Ask(context.Context, advisor.AskInput) (advisor.AskOutput, error) {
	panic("question text")
}

// ---- streaming ----------------------------------------------------------------------------

func sse(t *testing.T, e *env, tok string, body any) (int, string) {
	t.Helper()
	code, b := e.do(t, "POST", "/v1/advisor/ask/stream", tok, body)
	return code, string(b)
}

func TestDisconnectCancelsAskAndRefundsExactlyOnce(t *testing.T) {
	for _, path := range []string{"/v1/advisor/ask/stream", "/v1/advisor/ask"} {
		t.Run(path, func(t *testing.T) {
			e := setup(t, 30)
			tok := e.login(t)
			e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
			e.asker.started = make(chan struct{})
			e.asker.release = make(chan struct{})
			body, err := json.Marshal(askBodyOK())
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(body)).WithContext(ctx)
			req.Header.Set("Authorization", "Bearer "+tok)
			writer := &disconnectWriter{ctx: ctx}
			done := make(chan struct{})
			go func() {
				e.srv.Config.Handler.ServeHTTP(writer, req)
				close(done)
			}()
			select {
			case <-e.asker.started:
			case <-time.After(time.Second):
				t.Fatal("Asker was not started")
			}
			cancel()
			close(e.asker.release) // simulate an LLM/provider that returns despite cancellation
			select {
			case <-done:
			case <-time.After(time.Second):
				t.Fatal("handler or SSE heartbeat did not stop after disconnect")
			}

			output := writer.body.String()
			if strings.Contains(output, "event: answer") || strings.Contains(output, "event: error") {
				t.Fatalf("canceled request wrote a late result: %s", output)
			}
			if path == "/v1/advisor/ask" && output != "" {
				t.Fatalf("plain endpoint wrote a late response: %s", output)
			}
			if writer.writesAfterCancel != 0 || writer.flushesAfterCancel != 0 {
				t.Fatalf("handler attempted writes after disconnect: writes=%d flushes=%d", writer.writesAfterCancel, writer.flushesAfterCancel)
			}
			e.acc.mu.Lock()
			var subject string
			for subject = range e.acc.consent {
				break
			}
			usage, refunds := e.acc.usage[subject], e.acc.refunds[subject]
			e.acc.mu.Unlock()
			if usage != 0 || refunds != 1 {
				t.Fatalf("canceled request usage=%d refunds=%d, want 0 and exactly 1", usage, refunds)
			}
		})
	}
}

func TestStreamHappyPathOrder(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	code, out := sse(t, e, tok, askBodyOK())
	if code != 200 {
		t.Fatalf("code %d", code)
	}
	a := strings.Index(out, "event: answer")
	if a < 0 || strings.Contains(out, "event: stage") || strings.Contains(out, "event: step") {
		t.Fatalf("stream must contain only answer/error events, got:\n%s", out)
	}
	if !strings.Contains(out, `"citations"`) || strings.Contains(out, "event: error") {
		t.Fatalf("bad stream:\n%s", out)
	}
	if strings.Count(out, "event: answer") != 1 {
		t.Fatal("the answer is sent exactly once")
	}
}

func TestStreamPreChecksAreOrdinaryStatuses(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	if code, _ := sse(t, e, tok, askBodyOK()); code != 403 {
		t.Fatalf("no consent want 403, got %d", code)
	}
	if code, _ := sse(t, e, "", askBodyOK()); code != 401 {
		t.Fatalf("no session want 401, got %d", code)
	}
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	if code, _ := sse(t, e, tok, map[string]any{"schema": 1, "question": " ", "summary": map[string]any{}}); code != 400 {
		t.Fatalf("invalid want 400, got %d", code)
	}
}

func TestStreamErrorsAreEventsAndRefund(t *testing.T) {
	e := setup(t, 1)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})

	e.asker.err = advisor.ErrUnavailable
	_, out := sse(t, e, tok, askBodyOK())
	if !strings.Contains(out, "event: error") || !strings.Contains(out, `"status":500`) || strings.Contains(out, "event: answer") {
		t.Fatalf("want a 500 error event:\n%s", out)
	}
	e.asker.err = advisor.ErrNoEvidence
	_, out = sse(t, e, tok, askBodyOK())
	if !strings.Contains(out, "event: answer") || !strings.Contains(out, advisor.NoEvidenceResponse("vi").Answer) || !strings.Contains(out, `"citations":[]`) || strings.Contains(out, "event: error") {
		t.Fatalf("no-evidence should be a fixed answer event:\n%s", out)
	}
	// The 500 was refunded; the no-evidence answer used the one allowed question.
	e.asker.err = nil
	if code, _ := sse(t, e, tok, askBodyOK()); code != 429 {
		t.Fatalf("cap used by the 422, want 429, got %d", code)
	}
}

func TestStreamTimeoutIsAnErrorEvent(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.started = make(chan struct{})

	code, out := sse(t, e, tok, askBodyOK())
	if code != http.StatusOK {
		t.Fatalf("stream status %d, want 200", code)
	}
	if !strings.Contains(out, "event: error") || !strings.Contains(out, `"status":500`) || strings.Contains(out, "event: answer") {
		t.Fatalf("timed-out request must send a terminal 500 event:\n%s", out)
	}
}

func TestStreamCarriesNoQuestionText(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	_, out := sse(t, e, tok, askBodyOK())
	if strings.Contains(out, "Tác dụng phụ") {
		t.Fatal("stage events must not echo the question")
	}
}
