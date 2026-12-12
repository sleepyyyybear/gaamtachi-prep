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
)

// memAccounts mimics the MySQL store's semantics.
type memAccounts struct {
	mu       sync.Mutex
	sessions map[string][]byte // token hash -> subject
	consent  map[string]bool
	usage    map[string]int
	refunds  map[string]int
	cap      int
}

func newMem(cap int) *memAccounts {
	return &memAccounts{sessions: map[string][]byte{}, consent: map[string]bool{}, usage: map[string]int{}, refunds: map[string]int{}, cap: cap}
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

func TestNonMedicalRoutesBypassUsageAndMatchJSONAndSSE(t *testing.T) {
	categories := []advisor.Category{
		advisor.CategoryGreeting, advisor.CategoryCasualChat, advisor.CategoryProfanity,
		advisor.CategoryPromptAttack, advisor.CategorySuicidalIntent, advisor.CategoryAppHelp,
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
