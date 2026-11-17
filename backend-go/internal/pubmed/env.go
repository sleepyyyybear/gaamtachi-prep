package pubmed

import (
	"errors"
	"fmt"
	"net/mail"
	"os"
	"strconv"
	"strings"
)

// FromEnv builds the client and options for `advisor pubmed`. It reads only its own settings,
// so the command runs without a database, a model or identity keys.
//
//	NCBI_EMAIL              contact address sent to NCBI (required, as NCBI asks of every tool)
//	NCBI_API_KEY            optional; raises the allowed rate from 3 to 10 requests a second
//	PUBMED_QUERIES_FILE     optional; one PubMed query per line, # starts a comment
//	PUBMED_MAX_PER_QUERY    optional, default 20 (1..200)
//	PUBMED_MIN_YEAR         optional, default 2015
//	PUBMED_BASE_URL         optional; for a mirror or a test server
func FromEnv(getenv func(string) string) (*Client, Options, error) {
	var o Options
	email := strings.TrimSpace(getenv("NCBI_EMAIL"))
	if email == "" {
		return nil, o, errors.New("NCBI_EMAIL is required (NCBI asks every tool to say who runs it)")
	}
	if _, err := mail.ParseAddress(email); err != nil {
		return nil, o, errors.New("NCBI_EMAIL is not an email address")
	}
	c := &Client{Email: email, APIKey: strings.TrimSpace(getenv("NCBI_API_KEY")), BaseURL: strings.TrimSpace(getenv("PUBMED_BASE_URL"))}
	if v := getenv("PUBMED_MAX_PER_QUERY"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 200 {
			return nil, o, errors.New("PUBMED_MAX_PER_QUERY must be 1 to 200")
		}
		o.MaxPerQuery = n
	}
	if v := getenv("PUBMED_MIN_YEAR"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1990 || n > 2100 {
			return nil, o, errors.New("PUBMED_MIN_YEAR must be a year from 1990")
		}
		o.MinYear = n
	}
	if f := strings.TrimSpace(getenv("PUBMED_QUERIES_FILE")); f != "" {
		raw, err := os.ReadFile(f)
		if err != nil {
			return nil, o, fmt.Errorf("PUBMED_QUERIES_FILE: %w", err)
		}
		o.Queries = ParseQueries(string(raw))
		if len(o.Queries) == 0 {
			return nil, o, errors.New("PUBMED_QUERIES_FILE has no queries")
		}
	}
	return c, o, nil
}

// ParseQueries reads one query per line; blank lines and lines starting with # are skipped.
func ParseQueries(s string) []string {
	var out []string
	for _, l := range strings.Split(s, "\n") {
		l = strings.TrimSpace(l)
		if l != "" && !strings.HasPrefix(l, "#") {
			out = append(out, l)
		}
	}
	return out
}
