package auth

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"strings"
)

// TokenPrefix marks a session token (the phone and the OpenAPI document rely on it).
const TokenPrefix = "gs1."

// NewToken returns a fresh session token and the hash that is stored. The raw token is shown to
// the phone once and never written down on our side.
func NewToken() (raw string, hash []byte, err error) {
	b := make([]byte, 32)
	if _, err = rand.Read(b); err != nil {
		return "", nil, err
	}
	raw = TokenPrefix + base64.RawURLEncoding.EncodeToString(b)
	return raw, HashToken(raw), nil
}

// HashToken is SHA-256 of the token text.
func HashToken(raw string) []byte {
	sum := sha256.Sum256([]byte(raw))
	return sum[:]
}

// LooksLikeToken is a cheap shape check before any database lookup.
func LooksLikeToken(raw string) bool {
	return strings.HasPrefix(raw, TokenPrefix) && len(raw) > len(TokenPrefix)+20 && len(raw) < 200
}

// Subject is the keyed hash that identifies a person in every table:
// HMAC-SHA256(key, provider + ":" + sub). Google and Apple identities stay separate.
func Subject(key []byte, provider, sub string) []byte {
	m := hmac.New(sha256.New, key)
	m.Write([]byte(provider + ":" + sub))
	return m.Sum(nil)
}
