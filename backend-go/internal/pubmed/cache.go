// Package pubmed cache: disk cache for PubMed E-utilities search results and fetched article
// metadata. The cache is operational data: it is never ingested into the Advisor corpus, never
// committed, and contains no user questions, API keys, or email addresses.
//
// A fresh cache entry avoids calling NCBI. A stale entry is refreshed when possible; if NCBI is
// unavailable, the stale entry is used and uncached PMIDs are recorded in _review.csv.
//
// Files are written atomically (temp file + rename) so a crash cannot leave partial JSON.
package pubmed

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const (
	cacheSchemaVersion = 1

	// DefaultSearchCacheTTL is how long a search result is considered fresh.
	DefaultSearchCacheTTL = 24 * time.Hour
	// DefaultArticleCacheTTL is how long a fetched article is considered fresh. Retractions can
	// change, so articles are not cached permanently.
	DefaultArticleCacheTTL = 168 * time.Hour
)

type cacheSearchEntry struct {
	Schema    int    `json:"schema"`
	FetchedAt string `json:"fetched_at"`
	Search    struct {
		Term    string `json:"term"`
		Max     int    `json:"max"`
		MinYear int    `json:"min_year"`
	} `json:"search"`
	PMIDs []string `json:"pmids"`
}

type cacheArticleEntry struct {
	Schema    int     `json:"schema"`
	FetchedAt string  `json:"fetched_at"`
	PMID      string  `json:"pmid"`
	Article   Article `json:"article"`
}

// Cache is a disk-backed PubMed cache. When disabled it is a no-op passthrough.
type Cache struct {
	dir        string
	ttl        time.Duration
	articleTTL time.Duration
	enabled    bool
	only       bool
	logf       func(format string, args ...any)
}

// NewCache creates a cache rooted at dir. If enabled is false no directory is created and all
// lookups are misses. If enabled is true and dir cannot be created, an error is returned.
func NewCache(dir string, searchTTL, articleTTL time.Duration, enabled, only bool, logf func(format string, args ...any)) (*Cache, error) {
	if logf == nil {
		logf = func(string, ...any) {}
	}
	if !enabled {
		return &Cache{enabled: false, only: only, logf: logf}, nil
	}
	if err := os.MkdirAll(filepath.Join(dir, "articles"), 0o700); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(filepath.Join(dir, "searches"), 0o700); err != nil {
		return nil, err
	}
	return &Cache{
		dir:        dir,
		ttl:        searchTTL,
		articleTTL: articleTTL,
		enabled:    true,
		only:       only,
		logf:       logf,
	}, nil
}

func (c *Cache) searchPath(key string) string {
	return filepath.Join(c.dir, "searches", key+".json")
}

func (c *Cache) articlePath(pmid string) string {
	return filepath.Join(c.dir, "articles", "pmid-"+pmid+".json")
}

// searchCacheKey hashes the canonical search parameters. Email and API key are deliberately not
// included.
func searchCacheKey(term string, max, minYear int) string {
	h := sha256.Sum256([]byte(strings.Join([]string{term, fmt.Sprintf("%d", max), fmt.Sprintf("%d", minYear), "pubmed", "relevance"}, "|")))
	return fmt.Sprintf("%x", h)
}

func (c *Cache) GetSearch(key string) ([]string, bool, bool) {
	if !c.enabled {
		return nil, false, false
	}
	entry, err := readCacheFile[cacheSearchEntry](c.searchPath(key))
	if err != nil {
		return nil, false, false
	}
	stale := isStale(entry.FetchedAt, c.ttl)
	return entry.PMIDs, true, stale
}

func (c *Cache) PutSearch(key string, term string, max, minYear int, pmids []string) error {
	if !c.enabled {
		return nil
	}
	entry := cacheSearchEntry{
		Schema:    cacheSchemaVersion,
		FetchedAt: time.Now().UTC().Format(time.RFC3339),
	}
	entry.Search.Term = term
	entry.Search.Max = max
	entry.Search.MinYear = minYear
	entry.PMIDs = pmids
	return writeJSONFile(c.searchPath(key), entry, 0o600)
}

func (c *Cache) GetArticle(pmid string) (Article, bool, bool) {
	if !c.enabled {
		return Article{}, false, false
	}
	entry, err := readCacheFile[cacheArticleEntry](c.articlePath(pmid))
	if err != nil {
		return Article{}, false, false
	}
	stale := isStale(entry.FetchedAt, c.articleTTL)
	return entry.Article, true, stale
}

func (c *Cache) PutArticle(a Article) error {
	if !c.enabled {
		return nil
	}
	entry := cacheArticleEntry{
		Schema:    cacheSchemaVersion,
		FetchedAt: time.Now().UTC().Format(time.RFC3339),
		PMID:      a.PMID,
		Article:   a,
	}
	return writeJSONFile(c.articlePath(a.PMID), entry, 0o600)
}

func isStale(fetchedAt string, ttl time.Duration) bool {
	t, err := time.Parse(time.RFC3339, fetchedAt)
	if err != nil {
		return true
	}
	return time.Since(t) > ttl
}

func readCacheFile[T any](path string) (T, error) {
	var out T
	raw, err := os.ReadFile(path)
	if err != nil {
		return out, err
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return out, err
	}
	return out, nil
}

func writeJSONFile(path string, obj any, perm os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, perm)
	if err != nil {
		return err
	}
	if err := json.NewEncoder(f).Encode(obj); err != nil {
		_ = f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// cacheSettings reads PubMed cache settings from the environment.
type cacheSettings struct {
	Dir        string
	Enabled    bool
	Only       bool
	SearchTTL  time.Duration
	ArticleTTL time.Duration
}

func envSettings(getenv func(string) string) cacheSettings {
	s := cacheSettings{
		Dir:        strings.TrimSpace(getenv("PUBMED_CACHE_DIR")),
		Enabled:    true,
		SearchTTL:  DefaultSearchCacheTTL,
		ArticleTTL: DefaultArticleCacheTTL,
	}
	if s.Dir == "" {
		s.Dir = "corpus-pubmed-cache"
	}
	if v := strings.ToLower(strings.TrimSpace(getenv("PUBMED_CACHE"))); v == "off" {
		s.Enabled = false
	}
	s.Only = strings.EqualFold(strings.TrimSpace(getenv("PUBMED_CACHE_ONLY")), "true")
	if v := strings.TrimSpace(getenv("PUBMED_SEARCH_CACHE_TTL")); v != "" {
		if d, err := time.ParseDuration(v); err == nil {
			s.SearchTTL = d
		} else if sec, err := strconv.Atoi(v); err == nil {
			s.SearchTTL = time.Duration(sec) * time.Second
		}
	}
	if v := strings.TrimSpace(getenv("PUBMED_ARTICLE_CACHE_TTL")); v != "" {
		if d, err := time.ParseDuration(v); err == nil {
			s.ArticleTTL = d
		} else if sec, err := strconv.Atoi(v); err == nil {
			s.ArticleTTL = time.Duration(sec) * time.Second
		}
	}
	return s
}
