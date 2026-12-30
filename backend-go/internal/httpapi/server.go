// Package httpapi is the HTTP surface described in openapi.yaml. It depends on small interfaces
// only, so every handler is tested with fakes (no database, no model, no network).
package httpapi

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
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
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/gaamtachi/advisor/internal/accountstore"
	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
	"github.com/gaamtachi/advisor/internal/backupstore"
	"github.com/gaamtachi/advisor/internal/observability"
)

type Asker interface {
	Ask(ctx context.Context, in advisor.AskInput) (advisor.AskOutput, error)
}

type IDVerifier interface {
	Verify(ctx context.Context, token, nonce string) (string, error)
}

type Options struct {
	Accounts       accountstore.Accounts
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

var requestSequence atomic.Uint64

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
	mux.HandleFunc("PUT /v1/advisor/backup/events", s.pushBackupEvents)
	mux.HandleFunc("GET /v1/advisor/backup/events", s.pullBackupEvents)
	mux.HandleFunc("POST /v1/advisor/ask", s.ask)
	mux.HandleFunc("POST /v1/advisor/ask/stream", s.askStream)
	mux.HandleFunc("GET /v1/clinics.signed.json", s.static("clinics.signed.json"))
	mux.HandleFunc("GET /v1/clinical-config.signed.json", s.static("clinical-config.signed.json"))
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) })
	return s.trace(s.recoverer(mux))
}

func (s *Server) trace(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id := newRequestID()
		started := time.Now()
		recorder := &statusRecorder{ResponseWriter: w}
		recorder.Header().Set("X-Request-ID", id)
		req := r.WithContext(observability.WithRequestID(r.Context(), id))
		next.ServeHTTP(recorder, req)
		route := req.Pattern
		if route == "" {
			route = "unmatched"
		}
		s.o.Log.Info("http request", "request_id", id, "method", r.Method, "route", route,
			"status", recorder.status(), "duration_ms", time.Since(started).Milliseconds())
	})
}

func newRequestID() string {
	var id [16]byte
	if _, err := rand.Read(id[:]); err == nil {
		return hex.EncodeToString(id[:])
	}
	return strconv.FormatInt(time.Now().UnixNano(), 36) + "-" + strconv.FormatUint(requestSequence.Add(1), 36)
}

type statusRecorder struct {
	http.ResponseWriter
	code int
}

func (w *statusRecorder) WriteHeader(code int) {
	if w.code != 0 {
		return
	}
	w.code = code
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusRecorder) Write(data []byte) (int, error) {
	if w.code == 0 {
		w.WriteHeader(http.StatusOK)
	}
	return w.ResponseWriter.Write(data)
}

func (w *statusRecorder) Unwrap() http.ResponseWriter { return w.ResponseWriter }

func (w *statusRecorder) status() int {
	if w.code == 0 {
		return http.StatusOK
	}
	return w.code
}

func (s *Server) requestLogger(r *http.Request) *slog.Logger {
	return s.contextLogger(r.Context())
}

func (s *Server) contextLogger(ctx context.Context) *slog.Logger {
	if id := observability.RequestID(ctx); id != "" {
		return s.o.Log.With("request_id", id)
	}
	return s.o.Log
}

func (s *Server) logError(r *http.Request, message, action string, err error) {
	attrs := []any{"action", action}
	attrs = append(attrs, observability.ErrorAttrs(err)...)
	s.requestLogger(r).Error(message, attrs...)
}

func (s *Server) recoverer(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if rec := recover(); rec != nil {
				attrs := append([]any{"action", "http_handler"}, observability.PanicAttrs(rec)...)
				s.requestLogger(r).Error("panic in handler", attrs...)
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

type countingReadCloser struct {
	io.ReadCloser
	bytes int64
}

func (r *countingReadCloser) Read(p []byte) (int, error) {
	n, err := r.ReadCloser.Read(p)
	r.bytes += int64(n)
	return n, err
}

func readBackupJSON(w http.ResponseWriter, r *http.Request, into any) (int64, bool) {
	body := &countingReadCloser{ReadCloser: r.Body}
	r.Body = http.MaxBytesReader(w, body, backupstore.MaxBackupBodyBytes)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(into); err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			status(w, http.StatusRequestEntityTooLarge)
		} else {
			status(w, http.StatusBadRequest)
		}
		return body.bytes, false
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			status(w, http.StatusRequestEntityTooLarge)
		} else {
			status(w, http.StatusBadRequest)
		}
		return body.bytes, false
	}
	return body.bytes, true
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
		s.logError(r, "session lookup failed", "lookup_session", err)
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
			attrs := []any{"action", "create_session", "provider", provider}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			s.requestLogger(r).Error("create session failed", attrs...)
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
		s.logError(r, "revoke session failed", "revoke_session", err)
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

type backupEventBatch struct {
	Events []json.RawMessage `json:"events"`
}

type backupEventPushResponse struct {
	Accepted   int `json:"accepted"`
	Duplicates int `json:"duplicates"`
}

type backupEventPageResponse struct {
	Events     []json.RawMessage `json:"events"`
	NextCursor string            `json:"nextCursor"`
	HasMore    bool              `json:"hasMore"`
}

func (s *Server) pushBackupEvents(w http.ResponseWriter, r *http.Request) {
	subject, ok := s.advisorCaller(w, r)
	if !ok {
		return
	}
	var batch backupEventBatch
	requestBytes, ok := readBackupJSON(w, r, &batch)
	if !ok {
		return
	}
	if batch.Events == nil {
		status(w, http.StatusBadRequest)
		return
	}
	if len(batch.Events) > backupstore.MaxEventsPerBatch {
		status(w, http.StatusRequestEntityTooLarge)
		return
	}
	events := make([]backupstore.Event, 0, len(batch.Events))
	for _, payload := range batch.Events {
		if len(payload) > backupstore.MaxEventPayloadBytes {
			status(w, http.StatusRequestEntityTooLarge)
			return
		}
		var identity struct {
			ID string `json:"id"`
		}
		if err := json.Unmarshal(payload, &identity); err != nil || identity.ID == "" {
			status(w, http.StatusBadRequest)
			return
		}
		events = append(events, backupstore.Event{ID: identity.ID, Payload: payload})
	}
	result, err := s.o.Accounts.PushBackupEvents(r.Context(), subject, events)
	if err != nil {
		switch {
		case errors.Is(err, backupstore.ErrBatchTooLarge), errors.Is(err, backupstore.ErrEventTooLarge):
			status(w, http.StatusRequestEntityTooLarge)
		case errors.Is(err, backupstore.ErrEventConflict):
			status(w, http.StatusConflict)
		case errors.Is(err, backupstore.ErrInvalidEvent):
			status(w, http.StatusBadRequest)
		default:
			s.logError(r, "push backup events failed", "push_backup_events", err)
			status(w, http.StatusInternalServerError)
		}
		return
	}
	s.requestLogger(r).Info("advisor backup events uploaded",
		"accepted", result.Accepted, "duplicates", result.Duplicates, "byte_count", requestBytes)
	writeJSON(w, http.StatusOK, backupEventPushResponse{
		Accepted: result.Accepted, Duplicates: result.Duplicates,
	})
}

func (s *Server) pullBackupEvents(w http.ResponseWriter, r *http.Request) {
	subject, ok := s.advisorCaller(w, r)
	if !ok {
		return
	}
	query := r.URL.Query()
	for key := range query {
		if key != "after" && key != "limit" {
			status(w, http.StatusBadRequest)
			return
		}
	}
	after := uint64(0)
	if values, exists := query["after"]; exists {
		if len(values) != 1 {
			status(w, http.StatusBadRequest)
			return
		}
		var err error
		after, err = s.decodeBackupCursor(subject, values[0])
		if err != nil {
			status(w, http.StatusBadRequest)
			return
		}
	}
	limit := backupstore.MaxEventsPerBatch
	if values, exists := query["limit"]; exists {
		if len(values) != 1 {
			status(w, http.StatusBadRequest)
			return
		}
		parsed, err := strconv.Atoi(values[0])
		if err != nil || parsed < 1 || parsed > backupstore.MaxEventsPerBatch {
			status(w, http.StatusBadRequest)
			return
		}
		limit = parsed
	}
	page, err := s.o.Accounts.PullBackupEvents(r.Context(), subject, after, limit)
	if err != nil {
		if errors.Is(err, backupstore.ErrInvalidPageLimit) || errors.Is(err, backupstore.ErrCursorOutOfRange) {
			status(w, http.StatusBadRequest)
			return
		}
		s.logError(r, "pull backup events failed", "pull_backup_events", err)
		status(w, http.StatusInternalServerError)
		return
	}
	response := backupEventPageResponse{
		Events:     make([]json.RawMessage, 0, len(page.Events)),
		NextCursor: s.encodeBackupCursor(subject, page.NextCursor),
		HasMore:    page.HasMore,
	}
	var byteCount int
	for _, event := range page.Events {
		response.Events = append(response.Events, event.Payload)
		byteCount += len(event.Payload)
	}
	s.requestLogger(r).Info("advisor backup events restored",
		"event_count", len(page.Events), "byte_count", byteCount)
	writeJSON(w, http.StatusOK, response)
}

func (s *Server) encodeBackupCursor(subject []byte, cursor uint64) string {
	var encoded [8]byte
	binary.BigEndian.PutUint64(encoded[:], cursor)
	mac := s.backupCursorMAC(subject, encoded[:])
	return base64.RawURLEncoding.EncodeToString(append(encoded[:], mac...))
}

func (s *Server) decodeBackupCursor(subject []byte, cursor string) (uint64, error) {
	decoded, err := base64.RawURLEncoding.DecodeString(cursor)
	if err != nil || len(decoded) != 8+sha256.Size {
		return 0, backupstore.ErrCursorOutOfRange
	}
	mac := s.backupCursorMAC(subject, decoded[:8])
	if !hmac.Equal(decoded[8:], mac) {
		return 0, backupstore.ErrCursorOutOfRange
	}
	return binary.BigEndian.Uint64(decoded), nil
}

func (s *Server) backupCursorMAC(subject, cursor []byte) []byte {
	mac := hmac.New(sha256.New, s.o.SubjectKey)
	_, _ = mac.Write([]byte("advisor-backup-cursor-v1\x00"))
	_, _ = mac.Write(subject)
	_, _ = mac.Write(cursor)
	return mac.Sum(nil)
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
		s.logError(r, "set consent failed", "set_consent", err)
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
		s.logError(r, "erase advisor data failed", "erase_subject", err)
		status(w, http.StatusInternalServerError)
		return
	}
	status(w, http.StatusNoContent)
}

// ---- ask -------------------------------------------------------------------------------

type askBody struct {
	Schema       *int                       `json:"schema"`
	Question     *string                    `json:"question"`
	Conversation []advisor.ConversationTurn `json:"conversation"`
	Summary      map[string]json.RawMessage `json:"summary"`
}

type advisorUsageResponse struct {
	Remaining int `json:"remaining"`
	Total     int `json:"total"`
}

type askResponse struct {
	advisor.AskOutput
	Usage *advisorUsageResponse `json:"usage,omitempty"`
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
		s.logError(r, "consent lookup failed", "check_consent", err)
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
			attrs := []any{"action", "classify_advisor_request", "outcome", "classifier_error"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			s.requestLogger(r).Error("advisor routing unavailable", attrs...)
			status(w, http.StatusServiceUnavailable)
			return nil, in, nil, false
		}
		if !category.Valid() {
			s.requestLogger(r).Error("advisor routing unavailable", "action", "classify_advisor_request", "outcome", "invalid_category")
			status(w, http.StatusServiceUnavailable)
			return nil, in, nil, false
		}
		in.Classification = category
		if category != advisor.CategorySuicidalIntent {
			if routed, ok := advisor.NonMedicalResponse(category, in.Language); ok {
				return subject, in, &routed, true
			}
		}
		if category != advisor.CategoryMedical && category != advisor.CategorySuicidalIntent {
			s.requestLogger(r).Error("advisor routing unavailable", "action", "classify_advisor_request", "outcome", "unmapped_category")
			status(w, http.StatusServiceUnavailable)
			return nil, in, nil, false
		}
	}
	took, err := s.o.Accounts.TakeUsage(r.Context(), subject)
	if err != nil {
		s.logError(r, "take advisor usage failed", "take_usage", err)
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
	code := http.StatusInternalServerError
	if errors.Is(err, advisor.ErrProviderUnavailable) {
		code = http.StatusServiceUnavailable
	}
	s.logError(r, "advisor request failed", "advisor_pipeline", err)
	// Our failure: give the count back. A fresh context, because the request's may be spent.
	rc, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), 3*time.Second)
	defer cancel()
	if rerr := s.o.Accounts.RefundUsage(rc, subject); rerr != nil {
		s.logError(r, "refund advisor usage failed", "refund_usage", rerr)
	}
	return code
}

func (s *Server) advisorUsage(ctx context.Context, subject []byte) *advisorUsageResponse {
	used, total, err := s.o.Accounts.Usage(ctx, subject)
	if err != nil {
		attrs := []any{"action", "read_usage"}
		attrs = append(attrs, observability.ErrorAttrs(err)...)
		s.contextLogger(ctx).Error("advisor usage unavailable", attrs...)
		return nil
	}
	remaining := total - used
	if remaining < 0 {
		remaining = 0
	}
	return &advisorUsageResponse{Remaining: remaining, Total: total}
}

func setAskRoute(out *advisor.AskOutput, in advisor.AskInput) {
	out.Route = advisor.RouteAnswer
	if in.Classification == advisor.CategorySuicidalIntent {
		out.Route = advisor.RouteHelp
		out.Topic = "crisis"
	}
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
	setAskRoute(&out, in)
	writeJSON(w, http.StatusOK, askResponse{
		AskOutput: out,
		Usage:     s.advisorUsage(r.Context(), subject),
	})
}

// askStream is the same call as ask, answered as server-sent events (text/event-stream):
//
//	event: answer  data: {"answer":"...","citations":[...]}      once, already guarded
//	event: error   data: {"status":422|500|503}      instead of answer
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
	streamCtx, cancelStream := context.WithCancel(r.Context())
	defer cancelStream()
	ctx, cancelAsk := context.WithTimeout(streamCtx, s.o.AskTimeout)
	defer cancelAsk()
	var mu sync.Mutex
	writeFrame := func(frame string) bool {
		if streamCtx.Err() != nil {
			return false
		}
		mu.Lock()
		defer mu.Unlock()
		if streamCtx.Err() != nil {
			return false
		}
		written, err := io.WriteString(w, frame)
		if err != nil || written != len(frame) {
			if err == nil {
				err = io.ErrShortWrite
			}
			attrs := []any{"action", "write_stream_frame"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			s.requestLogger(r).Error("stream write failed", attrs...)
			cancelStream()
			return false
		}
		if err := rc.Flush(); err != nil {
			attrs := []any{"action", "flush_stream_frame"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			s.requestLogger(r).Error("stream flush failed", attrs...)
			cancelStream()
			return false
		}
		return true
	}
	send := func(event string, v any) bool {
		data, err := json.Marshal(v)
		if err != nil {
			attrs := []any{"action", "encode_stream_event"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			s.requestLogger(r).Error("stream event encoding failed", attrs...)
			cancelStream()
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
			case <-streamCtx.Done():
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
	if streamCtx.Err() != nil {
		s.outcome(r, subject, ctx.Err())
		return
	}
	if ctx.Err() != nil {
		err = ctx.Err()
	}
	if errors.Is(err, advisor.ErrNoEvidence) {
		out, err = advisor.NoEvidenceResponse(in.Language), nil
	}
	if code := s.outcome(r, subject, err); code != http.StatusOK {
		if streamCtx.Err() == nil {
			send("error", map[string]int{"status": code})
		}
		return
	}
	if streamCtx.Err() != nil {
		s.outcome(r, subject, ctx.Err())
		return
	}
	if ctx.Err() != nil {
		code := s.outcome(r, subject, ctx.Err())
		send("error", map[string]int{"status": code})
		return
	}
	setAskRoute(&out, in)
	if !send("answer", askResponse{
		AskOutput: out,
		Usage:     s.advisorUsage(ctx, subject),
	}) {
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
	if len(b.Conversation) > 5 {
		return in, false
	}
	for _, turn := range b.Conversation {
		turn.Question = strings.TrimSpace(turn.Question)
		turn.Answer = strings.TrimSpace(turn.Answer)
		if turn.Question == "" || advisor.RuneLen(turn.Question) > 500 ||
			turn.Answer == "" || advisor.RuneLen(turn.Answer) > 900 {
			return in, false
		}
		in.Conversation = append(in.Conversation, turn)
	}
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
