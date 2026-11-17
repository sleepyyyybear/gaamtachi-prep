package auth

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type fixture struct {
	key    *rsa.PrivateKey
	kid    string
	srv    *httptest.Server
	hits   atomic.Int32
	extra  map[string]*rsa.PrivateKey // served after the first fetch (rotation)
	rotate atomic.Bool
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	k, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	f := &fixture{key: k, kid: "k1", extra: map[string]*rsa.PrivateKey{}}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.hits.Add(1)
		keys := []map[string]string{jwk(f.kid, &f.key.PublicKey)}
		if f.rotate.Load() {
			for kid, pk := range f.extra {
				keys = append(keys, jwk(kid, &pk.PublicKey))
			}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"keys": keys})
	}))
	t.Cleanup(f.srv.Close)
	return f
}

func jwk(kid string, pub *rsa.PublicKey) map[string]string {
	return map[string]string{
		"kty": "RSA", "kid": kid, "alg": "RS256", "use": "sig",
		"n": base64.RawURLEncoding.EncodeToString(pub.N.Bytes()),
		"e": base64.RawURLEncoding.EncodeToString(big.NewInt(int64(pub.E)).Bytes()),
	}
}

func sign(t *testing.T, key *rsa.PrivateKey, kid string, claims map[string]any) string {
	t.Helper()
	h, _ := json.Marshal(map[string]string{"alg": "RS256", "kid": kid, "typ": "JWT"})
	c, _ := json.Marshal(claims)
	signing := base64.RawURLEncoding.EncodeToString(h) + "." + base64.RawURLEncoding.EncodeToString(c)
	sum := sha256.Sum256([]byte(signing))
	sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, sum[:])
	if err != nil {
		t.Fatal(err)
	}
	return signing + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func good(extra map[string]any) map[string]any {
	c := map[string]any{
		"iss": "https://accounts.google.com", "aud": "client-1", "sub": "1234",
		"exp": time.Now().Add(time.Hour).Unix(),
	}
	for k, v := range extra {
		c[k] = v
	}
	return c
}

func googleVerifier(f *fixture) *Verifier {
	return &Verifier{
		JWKSURL:   f.srv.URL,
		Issuers:   []string{"accounts.google.com", "https://accounts.google.com"},
		Audiences: []string{"client-1"},
		Nonce:     NonceEqual,
	}
}

func TestGoogleValidAndFailures(t *testing.T) {
	f := newFixture(t)
	v := googleVerifier(f)
	ctx := context.Background()

	sub, err := v.Verify(ctx, sign(t, f.key, f.kid, good(nil)), "")
	if err != nil || sub != "1234" {
		t.Fatalf("valid token: %v %q", err, sub)
	}

	other, _ := rsa.GenerateKey(rand.Reader, 2048)
	bad := map[string]string{
		"wrong aud": sign(t, f.key, f.kid, good(map[string]any{"aud": "someone-else"})),
		"wrong iss": sign(t, f.key, f.kid, good(map[string]any{"iss": "https://evil.example"})),
		"expired":   sign(t, f.key, f.kid, good(map[string]any{"exp": time.Now().Add(-time.Hour).Unix()})),
		"no sub":    sign(t, f.key, f.kid, good(map[string]any{"sub": ""})),
		"bad sig":   sign(t, other, f.kid, good(nil)),
		"garbage":   "not.a.jwt",
		"two parts": "a.b",
	}
	for name, tok := range bad {
		if _, err := v.Verify(ctx, tok, ""); err != ErrInvalidToken {
			t.Errorf("%s: want ErrInvalidToken, got %v", name, err)
		}
	}
}

func TestAudienceArray(t *testing.T) {
	f := newFixture(t)
	v := googleVerifier(f)
	tok := sign(t, f.key, f.kid, good(map[string]any{"aud": []string{"x", "client-1"}}))
	if _, err := v.Verify(context.Background(), tok, ""); err != nil {
		t.Fatal(err)
	}
}

func TestAlgNoneRefused(t *testing.T) {
	f := newFixture(t)
	v := googleVerifier(f)
	h := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"none","kid":"k1"}`))
	c, _ := json.Marshal(good(nil))
	tok := h + "." + base64.RawURLEncoding.EncodeToString(c) + "."
	if _, err := v.Verify(context.Background(), tok, ""); err != ErrInvalidToken {
		t.Fatal("alg none must be refused")
	}
}

func TestNonce(t *testing.T) {
	f := newFixture(t)
	v := googleVerifier(f)
	ctx := context.Background()
	tok := sign(t, f.key, f.kid, good(map[string]any{"nonce": "abc"}))
	if _, err := v.Verify(ctx, tok, "abc"); err != nil {
		t.Fatalf("matching nonce: %v", err)
	}
	if _, err := v.Verify(ctx, tok, "other"); err != ErrInvalidToken {
		t.Fatal("mismatched nonce must fail")
	}
	noNonce := sign(t, f.key, f.kid, good(nil))
	if _, err := v.Verify(ctx, noNonce, "abc"); err != ErrInvalidToken {
		t.Fatal("nonce sent but absent from token must fail")
	}
}

func TestAppleHashedNonceAndBundleAudience(t *testing.T) {
	f := newFixture(t)
	v := &Verifier{
		JWKSURL: f.srv.URL, Issuers: []string{"https://appleid.apple.com"},
		Audiences: []string{"com.gaamtachi.app"}, Nonce: NonceSHA256Hex,
	}
	raw := "raw-nonce-123"
	sum := sha256.Sum256([]byte(raw))
	claims := map[string]any{
		"iss": "https://appleid.apple.com", "aud": "com.gaamtachi.app", "sub": "000.abc",
		"exp": time.Now().Add(time.Hour).Unix(), "nonce": hex.EncodeToString(sum[:]),
		"email": "someone@example.com",
	}
	sub, err := v.Verify(context.Background(), sign(t, f.key, f.kid, claims), raw)
	if err != nil || sub != "000.abc" {
		t.Fatalf("apple: %v %q", err, sub)
	}
	if _, err := v.Verify(context.Background(), sign(t, f.key, f.kid, claims), "wrong"); err != ErrInvalidToken {
		t.Fatal("wrong raw nonce must fail")
	}
}

func TestUnknownKidRefetchesOnceAThrottled(t *testing.T) {
	f := newFixture(t)
	v := googleVerifier(f)
	ctx := context.Background()
	if _, err := v.Verify(ctx, sign(t, f.key, f.kid, good(nil)), ""); err != nil {
		t.Fatal(err)
	}
	first := f.hits.Load()

	newKey, _ := rsa.GenerateKey(rand.Reader, 2048)
	f.extra["k2"] = newKey
	f.rotate.Store(true)
	clock := time.Now().Add(2 * time.Minute)
	v.Now = func() time.Time { return clock }
	if _, err := v.Verify(ctx, sign(t, newKey, "k2", good(nil)), ""); err != nil {
		t.Fatalf("rotated key should be picked up: %v", err)
	}
	if f.hits.Load() != first+1 {
		t.Fatalf("want one refetch, got %d", f.hits.Load()-first)
	}

	// A flood of unknown kids must not fetch per request.
	hits := f.hits.Load()
	for i := 0; i < 20; i++ {
		_, _ = v.Verify(ctx, sign(t, newKey, "nope", good(nil)), "")
	}
	if f.hits.Load()-hits > 1 {
		t.Fatalf("refetch not throttled: %d fetches", f.hits.Load()-hits)
	}
}

func TestSessionTokenAndSubject(t *testing.T) {
	raw, hash, err := NewToken()
	if err != nil || !strings.HasPrefix(raw, TokenPrefix) || !LooksLikeToken(raw) {
		t.Fatalf("token %q %v", raw, err)
	}
	if !bytes.Equal(hash, HashToken(raw)) || bytes.Contains(hash, []byte(raw)) {
		t.Fatal("hash must be SHA-256 of the token")
	}
	raw2, _, _ := NewToken()
	if raw == raw2 {
		t.Fatal("tokens must differ")
	}

	key := bytes.Repeat([]byte{7}, 32)
	g, a := Subject(key, "google", "42"), Subject(key, "apple", "42")
	if bytes.Equal(g, a) {
		t.Fatal("providers must give separate identities")
	}
	if !bytes.Equal(g, Subject(key, "google", "42")) || len(g) != 32 {
		t.Fatal("subject must be stable and 32 bytes")
	}
	if bytes.Equal(g, Subject(bytes.Repeat([]byte{8}, 32), "google", "42")) {
		t.Fatal("subject must depend on the key")
	}
	if LooksLikeToken("eyJhbGciOi.J.x") {
		t.Fatal("a provider ID token is not a session token")
	}
}
