// Package httpapi is the HTTP surface described in openapi.yaml. It depends on small interfaces
// only, so every handler is tested with fakes (no database, no model, no network).
package httpapi

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
)

// Accounts is the identity, consent and usage store (MySQL in production).
type Accounts interface {
	CreateSession(ctx context.Context, tokenHash, subject []byte, provider string) error
	// LookupSession returns the subject for a live session and extends its lifetime.
	LookupSession(ctx context.Context, tokenHash []byte) (subject []byte, ok bool, err error)
	RevokeSession(ctx context.Context, tokenHash []byte) error
	SetConsent(ctx context.Context, subject []byte, granted bool) error
	HasConsent(ctx context.Context, subject []byte) (bool, error)
	EraseSubject(ctx context.Context, subject []byte) error
	// TakeUsage counts one question; false means the monthly cap is reached.
	TakeUsage(ctx context.Context, subject []byte) (bool, error)
	RefundUsage(ctx context.Context, subject []byte) error
}

type Asker interface {
	Ask(ctx context.Context, in advisor.AskInput) (advisor.AskOutput, error)
}

type IDVerifier interface {
	Verify(ctx context.Context, token, nonce string) (string, error)
}

type Options struct {
	Accounts       Accounts
	Asker          Asker
	Classifier     advisor.Classifier
	Google, Apple  IDVerifier
	SubjectKey     []byte
	SessionTTL     time.Duration
	AskTimeout     time.Duration
	SignedDir      string
	TrustedProxies []netip.Prefix
	RateAuth       int // per IP per minute
	RateAdvisor    int // per IP per minute
	RateIdentity   int // per subject per minute
	Log            *slog.Logger
	Now            func() time.Time
}

type Server struct {
	o       Options
	authIP  *limiter
	askIP   *limiter
	subject *limiter
	files   *fileCache
}

func New(o Options) *Server {
	if o.Log == nil {
		o.Log = slog.Default()
	}
	if o.Now == nil {
		o.Now = time.Now
	}
	return &Server{
		o:       o,
		authIP:  newLimiter(o.RateAuth, o.Now),
		askIP:   newLimiter(o.RateAdvisor, o.Now),
		subject: newLimiter(o.RateIdentity, o.Now),
		files:   &fileCache{dir: o.SignedDir, now: o.Now},
	}
}

// Handler returns the router with recovery in front.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /v1/auth/google", s.signIn("google", s.o.Google, "idToken"))
	mux.HandleFunc("POST /v1/auth/apple", s.signIn("apple", s.o.Apple, "identityToken"))
	mux.HandleFunc("POST /v1/auth/logout", s.logout)
	mux.HandleFunc("PUT /v1/advisor/consent", s.consent)
	mux.HandleFunc("DELETE /v1/advisor/data", s.erase)
	mux.HandleFunc("POST /v1/advisor/ask", s.ask)
	mux.HandleFunc("POST /v1/advisor/ask/stream", s.askStream)
	mux.HandleFunc("GET /v1/clinics.signed.json", s.static("clinics.signed.json"))
	mux.HandleFunc("GET /v1/clinical-config.signed.json", s.static("clinical-config.signed.json"))
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) })
	return s.recoverer(mux)
}

func (s *Server) recoverer(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if rec := recover(); rec != nil {
				s.o.Log.Error("panic in handler", "path", r.URL.Path) // never the value: it may hold request text
				w.WriteHeader(http.StatusInternalServerError)
			}
		}()
		next.ServeHTTP(w, r)
	})
}

// ---- helpers --------------------------------------------------------------------------

func (s *Server) clientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return host
	}
	for _, p := range s.o.TrustedProxies {
		if p.Contains(ip) {
			// Right-most untrusted address in X-Forwarded-For.
			parts := strings.Split(r.Header.Get("X-Forwarded-For"), ",")
			for i := len(parts) - 1; i >= 0; i-- {
				a, err := netip.ParseAddr(strings.TrimSpace(parts[i]))
				if err != nil {
					break
				}
				trusted := false
				for _, q := range s.o.TrustedProxies {
					trusted = trusted || q.Contains(a)
				}
				if !trusted {
					return a.String()
				}
			}
		}
	}
	return ip.String()
}

func status(w http.ResponseWriter, code int) { w.WriteHeader(code) }

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

// readJSON reads a small body. strict rejects unknown fields.
func readJSON(w http.ResponseWriter, r *http.Request, into any, strict bool) bool {
	r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
	dec := json.NewDecoder(r.Body)
	if strict {
		dec.DisallowUnknownFields()
	}
	if err := dec.Decode(into); err != nil {
		status(w, http.StatusBadRequest)
		return false
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		status(w, http.StatusBadRequest)
		return false
	}
	return true
}

// session resolves the bearer token. It answers 401 itself when there is no live session.
func (s *Server) session(w http.ResponseWriter, r *http.Request) (subject, tokenHash []byte, ok bool) {
	h := r.Header.Get("Authorization")
	raw, found := strings.CutPrefix(h, "Bearer ")
	if !found || !auth.LooksLikeToken(raw) {
		status(w, http.StatusUnauthorized)
		return nil, nil, false
	}
	hash := auth.HashToken(raw)
	subj, live, err := s.o.Accounts.LookupSession(r.Context(), hash)
	if err != nil {
		s.o.Log.Error("session lookup failed")
		status(w, http.StatusInternalServerError)
		return nil, nil, false
	}
	if !live {
		status(w, http.StatusUnauthorized)
		return nil, nil, false
	}
	return subj, hash, true
}

// ---- auth ----------------------------------------------------------------------------

func (s *Server) signIn(provider string, v IDVerifier, field string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.authIP.allow(s.clientIP(r)) {
			status(w, http.StatusTooManyRequests)
			return
		}
		var body map[string]string
		if !readJSON(w, r, &body, false) {
			return
		}
		for k := range body {
			if k != field && k != "nonce" {
				status(w, http.StatusBadRequest)
				return
			}
		}
		token := body[field]
		if token == "" {
			status(w, http.StatusBadRequest)
			return
		}
		sub, err := v.Verify(r.Context(), token, body["nonce"])
		if err != nil {
			status(w, http.StatusUnauthorized)
			return
		}
		subject := auth.Subject(s.o.SubjectKey, provider, sub)
		raw, hash, err := auth.NewToken()
		if err == nil {
			err = s.o.Accounts.CreateSession(r.Context(), hash, subject, provider)
		}
		if err != nil {
			s.o.Log.Error("create session failed", "provider", provider)
			status(w, http.StatusInternalServerError)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"sessionToken": raw, "expiresIn": int(s.o.SessionTTL / time.Second),
		})
	}
}

func (s *Server) logout(w http.ResponseWriter, r *http.Request) {
	_, hash, ok := s.session(w, r)
	if !ok {
		return
	}
	if err := s.o.Accounts.RevokeSession(r.Context(), hash); err != nil {
		status(w, http.StatusInternalServerError)
		return
	}
	status(w, http.StatusNoContent)
}

// ---- consent and erasure ---------------------------------------------------------------

// advisorCaller authenticates and applies the two rate limits shared by every /v1/advisor call.
func (s *Server) advisorCaller(w http.ResponseWriter, r *http.Request) (subject []byte, ok bool) {
	subject, _, ok = s.session(w, r)
	if !ok {
		return nil, false
	}
	if !s.askIP.allow(s.clientIP(r)) || !s.subject.allow(string(subject)) {
		status(w, http.StatusTooManyRequests)
		return nil, false
	}
	return subject, true
}

func (s *Server) consent(w http.ResponseWriter, r *http.Request) {
	subject, ok := s.advisorCaller(w, r)
	if !ok {
		return
	}
	var body struct {
		Granted *bool `json:"granted"`
	}
	if !readJSON(w, r, &body, true) {
		return
	}
	if body.Granted == nil {
		status(w, http.StatusBadRequest)
		return
	}
	if err := s.o.Accounts.SetConsent(r.Context(), subject, *body.Granted); err != nil {
		status(w, http.StatusInternalServerError)
		return
	}
	status(w, http.StatusNoContent)
}

func (s *Server) erase(w http.ResponseWriter, r *http.Request) {
	subject, ok := s.advisorCaller(w, r)
	if !ok {
		return
	}
	if err := s.o.Accounts.EraseSubject(r.Context(), subject); err != nil {
		status(w, http.StatusInternalServerError)
		return
	}
	status(w, http.StatusNoContent)
}

// ---- ask -------------------------------------------------------------------------------

type askBody struct {
	Schema   *int                       `json:"schema"`
	Question *string                    `json:"question"`
	Summary  map[string]json.RawMessage `json:"summary"`
}

// prepareAsk authenticates, applies request throttles and consent, then routes before monthly use.
func (s *Server) prepareAsk(w http.ResponseWriter, r *http.Request) (subject []byte, in advisor.AskInput, direct *advisor.AskOutput, ok bool) {
	subject, ok = s.advisorCaller(w, r)
	if !ok {
		return nil, in, nil, false
	}
	var body askBody
	if !readJSON(w, r, &body, false) {
		return nil, in, nil, false
	}
	in, valid := parseAsk(body)
	if !valid {
		status(w, http.StatusBadRequest)
		return nil, in, nil, false
	}
	consented, err := s.o.Accounts.HasConsent(r.Context(), subject)
	if err != nil {
		status(w, http.StatusInternalServerError)
		return nil, in, nil, false
	}
	if !consented {
		status(w, http.StatusForbidden)
		return nil, in, nil, false
	}
	if s.o.Classifier != nil {
		category, err := s.o.Classifier.Classify(r.Context(), in.Question)
		if err != nil {
			s.o.Log.Warn("advisor routing unavailable", "outcome", "classifier_error")
			status(w, http.StatusServiceUnavailable)
			return nil, in, nil, false
		}
		if !category.Valid() {
			s.o.Log.Warn("advisor routing unavailable", "outcome", "invalid_category")
			status(w, http.StatusServiceUnavailable)
			return nil, in, nil, false
		}
		if routed, ok := advisor.NonMedicalResponse(category, in.Language); ok {
			return subject, in, &routed, true
		}
		if category != advisor.CategoryMedical {
			s.o.Log.Warn("advisor routing unavailable", "outcome", "unmapped_category")
			status(w, http.StatusServiceUnavailable)
			return nil, in, nil, false
		}
	}
	took, err := s.o.Accounts.TakeUsage(r.Context(), subject)
	if err != nil {
		status(w, http.StatusInternalServerError)
		return nil, in, nil, false
	}
	if !took {
		status(w, http.StatusTooManyRequests)
		return nil, in, nil, false
	}
	return subject, in, nil, true
}

// outcome maps a pipeline result to the status the phone sees, refunding the person's count when
// the failure was ours.
func (s *Server) outcome(r *http.Request, subject []byte, err error) int {
	switch {
	case err == nil:
		return http.StatusOK
	case errors.Is(err, advisor.ErrNoEvidence):
		return http.StatusUnprocessableEntity
	}
	// Our failure: give the count back. A fresh context, because the request's may be spent.
	rc, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 3*time.Second)
	defer cancel()
	if rerr := s.o.Accounts.RefundUsage(rc, subject); rerr != nil {
		s.o.Log.Error("refund failed")
	}
	return http.StatusInternalServerError
}

func (s *Server) ask(w http.ResponseWriter, r *http.Request) {
	subject, in, direct, ok := s.prepareAsk(w, r)
	if !ok {
		return
	}
	if direct != nil {
		writeJSON(w, http.StatusOK, *direct)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), s.o.AskTimeout)
	defer cancel()
	out, err := s.o.Asker.Ask(ctx, in)
	if ctx.Err() != nil {
		err = ctx.Err()
	}
	if errors.Is(err, advisor.ErrNoEvidence) {
		out, err = advisor.NoEvidenceResponse(in.Language), nil
	}
	if code := s.outcome(r, subject, err); code != http.StatusOK {
		if ctx.Err() == nil {
			status(w, code)
		}
		return
	}
	if ctx.Err() != nil {
		s.outcome(r, subject, ctx.Err())
		return
	}
	out.Route = advisor.RouteAnswer
	writeJSON(w, http.StatusOK, out)
}

// askStream is the same call as ask, answered as server-sent events (text/event-stream):
//
//	event: answer  data: {"answer":"...","citations":[...]}      once, already guarded
//	event: error   data: {"status":422|500}          instead of answer
//
// The answer text is sent once, after the output guard has accepted it, so the phone never shows
// text the guard would have rejected. Failures before the model runs (401, 400, 403, 429) are
// ordinary status codes, not events.
func (s *Server) askStream(w http.ResponseWriter, r *http.Request) {
	subject, in, direct, ok := s.prepareAsk(w, r)
	if !ok {
		return
	}
	rc := http.NewResponseController(w)
	h := w.Header()
	h.Set("Content-Type", "text/event-stream")
	h.Set("Cache-Control", "no-store")
	h.Set("X-Accel-Buffering", "no") // proxies must not hold events back
	w.WriteHeader(http.StatusOK)
	ctx, cancel := context.WithTimeout(r.Context(), s.o.AskTimeout)
	defer cancel()
	var mu sync.Mutex
	writeFrame := func(frame string) bool {
		if ctx.Err() != nil {
			return false
		}
		mu.Lock()
		defer mu.Unlock()
		if ctx.Err() != nil {
			return false
		}
		written, err := io.WriteString(w, frame)
		if err != nil || written != len(frame) {
			cancel()
			return false
		}
		if err := rc.Flush(); err != nil {
			cancel()
			return false
		}
		return true
	}
	send := func(event string, v any) bool {
		data, err := json.Marshal(v)
		if err != nil {
			cancel()
			return false
		}
		return writeFrame(fmt.Sprintf("event: %s\ndata: %s\n\n", event, data))
	}
	ping := func() bool {
		return writeFrame(": ping\n\n")
	}
	// Keep the connection alive through a slow model call.
	done, stopped := make(chan struct{}), make(chan struct{})
	defer func() { close(done); <-stopped }() // no ping may land after the handler returns
	go func() {
		defer close(stopped)
		t := time.NewTicker(8 * time.Second)
		defer t.Stop()
		for {
			select {
			case <-done:
				return
			case <-ctx.Done():
				return
			case <-t.C:
				if !ping() {
					return
				}
			}
		}
	}()
	if direct != nil {
		send("answer", *direct)
		return
	}

	out, err := s.o.Asker.Ask(ctx, in)
	if ctx.Err() != nil {
		s.outcome(r, subject, ctx.Err())
		return
	}
	if errors.Is(err, advisor.ErrNoEvidence) {
		out, err = advisor.NoEvidenceResponse(in.Language), nil
	}
	if code := s.outcome(r, subject, err); code != http.StatusOK {
		if ctx.Err() == nil {
			send("error", map[string]int{"status": code})
		}
		return
	}
	if ctx.Err() != nil {
		s.outcome(r, subject, ctx.Err())
		return
	}
	out.Route = advisor.RouteAnswer
	if !send("answer", out) {
		err := ctx.Err()
		if err == nil {
			err = context.Canceled
		}
		s.outcome(r, subject, err)
	}
}

// parseAsk validates the request (BACKEND_SPEC §9.1 step 2). Unknown summary keys are dropped.
func parseAsk(b askBody) (advisor.AskInput, bool) {
	var in advisor.AskInput
	if b.Schema == nil || *b.Schema != 1 || b.Question == nil || b.Summary == nil {
		return in, false
	}
	q := strings.TrimSpace(*b.Question)
	if q == "" || advisor.RuneLen(q) > 500 {
		return in, false
	}
	in.Question = q
	in.Language = "en"
	if raw, ok := b.Summary["language"]; ok {
		var l string
		if json.Unmarshal(raw, &l) != nil || (l != "en" && l != "vi") {
			return in, false
		}
		in.Language = l
	}
	if raw, ok := b.Summary["streak"]; ok {
		var n int
		if json.Unmarshal(raw, &n) != nil || n < 0 {
			return in, false
		}
		in.Streak = n
	}
	if raw, ok := b.Summary["regimen"]; ok && string(raw) != "null" {
		var reg string
		if json.Unmarshal(raw, &reg) != nil {
			return in, false
		}
		if len([]rune(reg)) > 40 {
			reg = string([]rune(reg)[:40])
		}
		in.Regimen = reg
	}
	return in, true
}

// ---- static signed files ---------------------------------------------------------------

type fileCache struct {
	dir string
	now func() time.Time
	mu  sync.Mutex
	m   map[string]cached
}

type cached struct {
	data []byte
	etag string
	read time.Time
}

func (c *fileCache) get(name string) (cached, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if e, ok := c.m[name]; ok && c.now().Sub(e.read) < 30*time.Second {
		return e, true
	}
	data, err := os.ReadFile(filepath.Join(c.dir, name))
	if err != nil {
		delete(c.m, name)
		return cached{}, false
	}
	sum := sha256.Sum256(data)
	e := cached{data: data, etag: `"` + hex.EncodeToString(sum[:16]) + `"`, read: c.now()}
	if c.m == nil {
		c.m = map[string]cached{}
	}
	c.m[name] = e
	return e, true
}

func (s *Server) static(name string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		f, ok := s.files.get(name)
		if !ok {
			status(w, http.StatusNotFound)
			return
		}
		w.Header().Set("ETag", f.etag)
		w.Header().Set("Cache-Control", "public, max-age=300")
		if match := r.Header.Get("If-None-Match"); match != "" && strings.Contains(match, f.etag) {
			status(w, http.StatusNotModified)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write(f.data)
	}
}
