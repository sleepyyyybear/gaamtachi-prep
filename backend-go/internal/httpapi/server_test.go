package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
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
)

// memAccounts mimics the MySQL store's semantics.
type memAccounts struct {
	mu       sync.Mutex
	sessions map[string][]byte // token hash -> subject
	consent  map[string]bool
	usage    map[string]int
	cap      int
}

func newMem(cap int) *memAccounts {
	return &memAccounts{sessions: map[string][]byte{}, consent: map[string]bool{}, usage: map[string]int{}, cap: cap}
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
	for h, subj := range m.sessions {
		if string(subj) == string(s) {
			delete(m.sessions, h)
		}
	}
	return nil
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
func (m *memAccounts) RefundUsage(_ context.Context, s []byte) error {
	m.mu.Lock()
	defer m.mu.Unlock()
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
	out   advisor.AskOutput
	err   error
	got   advisor.AskInput
	calls int
}

func (f *fakeAsker) Ask(ctx context.Context, in advisor.AskInput) (advisor.AskOutput, error) {
	advisor.Report(ctx, advisor.StageSearching)
	advisor.Report(ctx, advisor.StageWriting)
	f.calls++
	f.got = in
	return f.out, f.err
}

type env struct {
	srv   *httptest.Server
	acc   *memAccounts
	asker *fakeAsker
	logs  *bytes.Buffer
	now   *time.Time
}

func setup(t *testing.T, cap int) *env {
	t.Helper()
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "clinics.signed.json"), []byte(`{"keyId":"k"}`), 0o600)
	e := &env{acc: newMem(cap), logs: &bytes.Buffer{}}
	e.asker = &fakeAsker{out: advisor.AskOutput{Answer: "ok", Citations: []advisor.Citation{{Title: "T", Version: "1"}}}}
	now := time.Now()
	e.now = &now
	s := New(Options{
		Accounts: e.acc, Asker: e.asker, Google: fakeVerifier{"g-sub-SECRET"}, Apple: fakeVerifier{"a-sub"},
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
		"summary": map[string]any{"streak": 3, "regimen": "daily", "language": "vi", "extra": "dropped"}}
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

func TestNoEvidenceIs422(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.err = advisor.ErrNoEvidence
	if code, _ := e.do(t, "POST", "/v1/advisor/ask", tok, askBodyOK()); code != 422 {
		t.Fatalf("want 422, got %d", code)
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
}

func TestPanicIs500NotCrash(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	e.asker.err = nil
	s := New(Options{Accounts: e.acc, Asker: panicAsker{}, Google: fakeVerifier{"s"}, Apple: fakeVerifier{"s"},
		SubjectKey: bytes.Repeat([]byte{1}, 32), AskTimeout: time.Second, SignedDir: t.TempDir(), Now: time.Now})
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

func TestStreamHappyPathOrder(t *testing.T) {
	e := setup(t, 30)
	tok := e.login(t)
	e.do(t, "PUT", "/v1/advisor/consent", tok, map[string]bool{"granted": true})
	code, out := sse(t, e, tok, askBodyOK())
	if code != 200 {
		t.Fatalf("code %d", code)
	}
	u := strings.Index(out, `"stage":"understanding"`)
	s := strings.Index(out, `"stage":"searching"`)
	w := strings.Index(out, `"stage":"writing"`)
	a := strings.Index(out, "event: answer")
	if u < 0 || !(u < s && s < w && w < a) {
		t.Fatalf("events out of order:\n%s", out)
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
	if !strings.Contains(out, `"status":422`) {
		t.Fatalf("want a 422 error event:\n%s", out)
	}
	// The 500 was refunded; the 422 used the one allowed question.
	e.asker.err = nil
	if code, _ := sse(t, e, tok, askBodyOK()); code != 429 {
		t.Fatalf("cap used by the 422, want 429, got %d", code)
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
