// Package auth verifies Google and Apple identity tokens and makes session tokens.
//
// Verification is plain RS256 with the standard library: a JWT is three base64url parts, and the
// provider publishes its keys as a JWKS document. Keys are cached and refreshed only when a token
// names an unknown key id (at most once a minute, so a flood of bad tokens cannot make us fetch
// per request).
package auth

import (
	"context"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"strings"
	"sync"
	"time"
)

// ErrInvalidToken is returned for every verification failure. Callers answer 401 with no detail.
var ErrInvalidToken = errors.New("invalid identity token")

// NonceMode says how the token's nonce claim relates to the nonce the phone sent.
type NonceMode int

const (
	// NonceEqual: the claim equals the nonce (Google).
	NonceEqual NonceMode = iota
	// NonceSHA256Hex: the claim equals the lower-case hex SHA-256 of the nonce (Apple).
	NonceSHA256Hex
)

// Verifier checks identity tokens from one provider.
type Verifier struct {
	JWKSURL   string
	Issuers   []string
	Audiences []string
	Nonce     NonceMode
	Client    *http.Client
	Now       func() time.Time // tests; nil means time.Now
	Skew      time.Duration    // clock skew allowed on exp/nbf; zero means 60 s

	mu          sync.Mutex
	keys        map[string]*rsa.PublicKey
	lastRefresh time.Time
}

type header struct {
	Alg string `json:"alg"`
	Kid string `json:"kid"`
}

type claims struct {
	Iss   string          `json:"iss"`
	Sub   string          `json:"sub"`
	Aud   json.RawMessage `json:"aud"`
	Exp   float64         `json:"exp"`
	Nbf   float64         `json:"nbf"`
	Nonce string          `json:"nonce"`
}

func (v *Verifier) now() time.Time {
	if v.Now != nil {
		return v.Now()
	}
	return time.Now()
}

// Verify returns the token's `sub`. nonce may be empty, in which case the nonce claim is not
// checked. The e-mail and name claims are never read.
func (v *Verifier) Verify(ctx context.Context, token, nonce string) (string, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return "", ErrInvalidToken
	}
	var h header
	if !decodePart(parts[0], &h) || h.Alg != "RS256" || h.Kid == "" {
		return "", ErrInvalidToken
	}
	var c claims
	if !decodePart(parts[1], &c) {
		return "", ErrInvalidToken
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return "", ErrInvalidToken
	}
	key, err := v.key(ctx, h.Kid)
	if err != nil {
		return "", ErrInvalidToken
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if rsa.VerifyPKCS1v15(key, crypto.SHA256, digest[:], sig) != nil {
		return "", ErrInvalidToken
	}

	skew := v.Skew
	if skew == 0 {
		skew = 60 * time.Second
	}
	now := v.now()
	if c.Exp == 0 || now.After(time.Unix(int64(c.Exp), 0).Add(skew)) {
		return "", ErrInvalidToken
	}
	if c.Nbf != 0 && now.Add(skew).Before(time.Unix(int64(c.Nbf), 0)) {
		return "", ErrInvalidToken
	}
	if !contains(v.Issuers, c.Iss) || c.Sub == "" || !audienceOK(c.Aud, v.Audiences) {
		return "", ErrInvalidToken
	}
	if nonce != "" {
		want := nonce
		if v.Nonce == NonceSHA256Hex {
			sum := sha256.Sum256([]byte(nonce))
			want = hex.EncodeToString(sum[:])
		}
		if c.Nonce == "" || subtle.ConstantTimeCompare([]byte(c.Nonce), []byte(want)) != 1 {
			return "", ErrInvalidToken
		}
	}
	return c.Sub, nil
}

func decodePart(part string, into any) bool {
	raw, err := base64.RawURLEncoding.DecodeString(part)
	if err != nil {
		return false
	}
	return json.Unmarshal(raw, into) == nil
}

func contains(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}

// audienceOK accepts "aud" as a string or an array of strings.
func audienceOK(raw json.RawMessage, allowed []string) bool {
	var one string
	if json.Unmarshal(raw, &one) == nil {
		return contains(allowed, one)
	}
	var many []string
	if json.Unmarshal(raw, &many) == nil {
		for _, a := range many {
			if contains(allowed, a) {
				return true
			}
		}
	}
	return false
}

func (v *Verifier) key(ctx context.Context, kid string) (*rsa.PublicKey, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	if k, ok := v.keys[kid]; ok {
		return k, nil
	}
	if v.keys != nil && v.now().Sub(v.lastRefresh) < time.Minute {
		return nil, fmt.Errorf("unknown key id")
	}
	if err := v.refreshLocked(ctx); err != nil {
		return nil, err
	}
	if k, ok := v.keys[kid]; ok {
		return k, nil
	}
	return nil, fmt.Errorf("unknown key id")
}

func (v *Verifier) refreshLocked(ctx context.Context) error {
	client := v.Client
	if client == nil {
		client = &http.Client{Timeout: 5 * time.Second}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, v.JWKSURL, nil)
	if err != nil {
		return err
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("jwks: status %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return err
	}
	var doc struct {
		Keys []struct {
			Kty string `json:"kty"`
			Kid string `json:"kid"`
			N   string `json:"n"`
			E   string `json:"e"`
		} `json:"keys"`
	}
	if err := json.Unmarshal(body, &doc); err != nil {
		return err
	}
	keys := make(map[string]*rsa.PublicKey, len(doc.Keys))
	for _, k := range doc.Keys {
		if k.Kty != "RSA" || k.Kid == "" {
			continue
		}
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if err1 != nil || err2 != nil || len(n) == 0 || len(e) == 0 {
			continue
		}
		exp := new(big.Int).SetBytes(e)
		if !exp.IsInt64() || exp.Int64() > 1<<31-1 {
			continue
		}
		keys[k.Kid] = &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(exp.Int64())}
	}
	if len(keys) == 0 {
		return errors.New("jwks: no usable keys")
	}
	v.keys = keys
	v.lastRefresh = v.now()
	return nil
}
