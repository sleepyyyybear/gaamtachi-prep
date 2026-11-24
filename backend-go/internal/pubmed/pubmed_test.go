package pubmed

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/corpus"
)

const long = "Adherence to daily oral PrEP was higher when reminders were used and when participants felt no stigma at the clinic. " +
	"We followed participants for twelve months and measured tenofovir levels in blood at each visit, comparing groups with and without reminders. " +
	"Reminders were associated with higher drug levels, and missed doses were most common in the first three months of use."

func fixture(extra string) string {
	return `<?xml version="1.0"?><PubmedArticleSet>
<PubmedArticle><MedlineCitation><PMID Version="1">111</PMID><Article>
<Journal><Title>Journal of  Testing</Title><JournalIssue><PubDate><Year>2023</Year></PubDate></JournalIssue></Journal>
<ArticleTitle>Reminders and <i>PrEP</i> adherence &amp; stigma</ArticleTitle>
<Abstract><AbstractText Label="BACKGROUND">Short intro.</AbstractText><AbstractText Label="RESULTS">` + long + `</AbstractText></Abstract>
<Language>eng</Language>
<PublicationTypeList><PublicationType>Randomized Controlled Trial</PublicationType><PublicationType>Journal Article</PublicationType></PublicationTypeList>
<ELocationID EIdType="doi" ValidYN="Y">10.1000/abc</ELocationID>
</Article></MedlineCitation></PubmedArticle>
<PubmedArticle><MedlineCitation><PMID>222</PMID><Article>
<Journal><Title>Letters</Title><JournalIssue><PubDate><MedlineDate>2022 Jan-Feb</MedlineDate></PubDate></JournalIssue></Journal>
<ArticleTitle>A letter</ArticleTitle><Abstract><AbstractText>` + long + `</AbstractText></Abstract><Language>eng</Language>
<PublicationTypeList><PublicationType>Letter</PublicationType></PublicationTypeList></Article></MedlineCitation></PubmedArticle>
<PubmedArticle><MedlineCitation><PMID>333</PMID><Article>
<Journal><Title>Old</Title><JournalIssue><PubDate><Year>2010</Year></PubDate></JournalIssue></Journal>
<ArticleTitle>Too old</ArticleTitle><Abstract><AbstractText>` + long + `</AbstractText></Abstract><Language>eng</Language>
<PublicationTypeList><PublicationType>Review</PublicationType></PublicationTypeList></Article></MedlineCitation></PubmedArticle>
<PubmedArticle><MedlineCitation><PMID>444</PMID><Article>
<Journal><Title>Gone</Title><JournalIssue><PubDate><Year>2022</Year></PubDate></JournalIssue></Journal>
<ArticleTitle>Retracted: something</ArticleTitle><Abstract><AbstractText>` + long + `</AbstractText></Abstract><Language>eng</Language>
<PublicationTypeList><PublicationType>Meta-Analysis</PublicationType></PublicationTypeList></Article></MedlineCitation></PubmedArticle>
<PubmedArticle><MedlineCitation><PMID>555</PMID><Article>
<Journal><Title>NoAbs</Title><JournalIssue><PubDate><Year>2022</Year></PubDate></JournalIssue></Journal>
<ArticleTitle>No abstract</ArticleTitle><Language>eng</Language>
<PublicationTypeList><PublicationType>Systematic Review</PublicationType></PublicationTypeList></Article></MedlineCitation></PubmedArticle>
<PubmedArticle><MedlineCitation><PMID>666</PMID><Article>
<Journal><Title>Fr</Title><JournalIssue><PubDate><Year>2022</Year></PubDate></JournalIssue></Journal>
<ArticleTitle>En français</ArticleTitle><Abstract><AbstractText>` + long + `</AbstractText></Abstract><Language>fre</Language>
<PublicationTypeList><PublicationType>Review</PublicationType></PublicationTypeList></Article></MedlineCitation></PubmedArticle>
` + extra + `</PubmedArticleSet>`
}

func newServer(t *testing.T, hits *int32) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(hits, 1)
		switch {
		case strings.HasSuffix(r.URL.Path, "/esearch.fcgi"):
			q := r.URL.Query()
			if q.Get("tool") == "" || q.Get("email") != "ops@example.org" {
				http.Error(w, "identify yourself", 400)
				return
			}
			_, _ = w.Write([]byte(`{"esearchresult":{"idlist":["111","222","333","444","555","666"]}}`))
		case strings.HasSuffix(r.URL.Path, "/efetch.fcgi"):
			if r.Method != http.MethodPost {
				http.Error(w, "post", 405)
				return
			}
			_, _ = w.Write([]byte(fixture("")))
		default:
			http.NotFound(w, r)
		}
	}))
}

func TestParseArticles(t *testing.T) {
	arts, err := ParseArticles([]byte(fixture("")))
	if err != nil || len(arts) != 6 {
		t.Fatalf("got %d, %v", len(arts), err)
	}
	a := arts[0]
	if a.Title != "Reminders and PrEP adherence & stigma" {
		t.Errorf("title: %q", a.Title)
	}
	if a.Journal != "Journal of Testing" || a.Year != 2023 || a.DOI != "10.1000/abc" || a.Language != "eng" {
		t.Errorf("fields: %+v", a)
	}
	if len(a.Sections) != 2 || a.Sections[0].Label != "Background" {
		t.Errorf("sections: %+v", a.Sections)
	}
	if arts[1].Year != 2022 { // MedlineDate "2022 Jan-Feb"
		t.Errorf("medline date: %d", arts[1].Year)
	}
	if !arts[3].Retracted || arts[0].Retracted {
		t.Error("retraction flags wrong")
	}
	if _, err := ParseArticles([]byte("<nope")); err == nil {
		t.Error("bad XML accepted")
	}
}

func TestRetractionNoticeInCorrections(t *testing.T) {
	x := `<PubmedArticleSet><PubmedArticle><MedlineCitation><PMID>9</PMID><Article><ArticleTitle>T</ArticleTitle></Article>
<CommentsCorrectionsList><CommentsCorrections RefType="RetractionIn"><PMID>10</PMID></CommentsCorrections></CommentsCorrectionsList>
</MedlineCitation></PubmedArticle></PubmedArticleSet>`
	arts, _ := ParseArticles([]byte(x))
	if len(arts) != 1 || !arts[0].Retracted {
		t.Fatalf("%+v", arts)
	}
}

func TestRejectRules(t *testing.T) {
	var o Options
	o.defaults()
	arts, _ := ParseArticles([]byte(fixture("")))
	want := map[string]string{"111": "", "222": "publication type not in the list", "333": "too old",
		"444": "retracted", "555": "no or short abstract", "666": "not English"}
	for _, a := range arts {
		if got := o.Reject(a); got != want[a.PMID] {
			t.Errorf("%s: got %q want %q", a.PMID, got, want[a.PMID])
		}
	}
}

func TestExportWritesOnlyKeptArticlesAndAReviewList(t *testing.T) {
	var hits int32
	srv := newServer(t, &hits)
	defer srv.Close()
	c := &Client{BaseURL: srv.URL, Email: "ops@example.org", MinGap: time.Millisecond}
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	defer os.Unsetenv("PUBMED_CACHE_DIR")
	rep, err := Export(context.Background(), c, Options{Queries: []string{"q1", "q2"}}, dir)
	if err != nil {
		t.Fatal(err)
	}
	if rep.Found != 6 || rep.Written != 1 || rep.Rejected["retracted"] != 1 || rep.Rejected["too old"] != 1 {
		t.Fatalf("report %+v", rep)
	}
	files, _ := filepath.Glob(filepath.Join(dir, "pmid-*.md"))
	if len(files) != 1 || !strings.HasSuffix(files[0], "pmid-111.md") {
		t.Fatalf("files %v", files)
	}
	csv, _ := os.ReadFile(filepath.Join(dir, "_review.csv"))
	if !strings.Contains(string(csv), "left out: retracted") || !strings.Contains(string(csv), "kept") {
		t.Errorf("review list: %s", csv)
	}
}

func TestExportUsesCacheOnSecondRun(t *testing.T) {
	var hits int32
	srv := newServer(t, &hits)
	defer srv.Close()
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	defer os.Unsetenv("PUBMED_CACHE_DIR")

	opts := Options{Queries: []string{"q1", "q2"}}
	if _, err := Export(context.Background(), &Client{BaseURL: srv.URL, Email: "ops@example.org", MinGap: time.Millisecond}, opts, dir); err != nil {
		t.Fatal(err)
	}
	firstHits := hits

	if _, err := Export(context.Background(), &Client{BaseURL: srv.URL, Email: "ops@example.org", MinGap: time.Millisecond}, opts, dir); err != nil {
		t.Fatal(err)
	}
	if hits != firstHits {
		t.Fatalf("second export made %d new NCBI requests, want 0", hits-firstHits)
	}
}

func TestSearchCacheStaleFallsBackOnFailure(t *testing.T) {
	var hits int32
	warm := newServer(t, &hits)
	defer warm.Close()
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	defer os.Unsetenv("PUBMED_CACHE_DIR")
	_ = os.Setenv("PUBMED_SEARCH_CACHE_TTL", "-1s")
	defer os.Unsetenv("PUBMED_SEARCH_CACHE_TTL")

	cache, err := NewCache(dir, -1*time.Second, DefaultArticleCacheTTL, true, false, func(string, ...any) {})
	if err != nil {
		t.Fatal(err)
	}
	c := &Client{BaseURL: warm.URL, Email: "ops@example.org", MinGap: time.Millisecond, Cache: cache}
	if _, err := Export(context.Background(), c, Options{Queries: []string{"q"}}, dir); err != nil {
		t.Fatal(err)
	}

	fail := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&hits, 1)
		w.WriteHeader(http.StatusInternalServerError)
	}))
	defer fail.Close()
	c.BaseURL = fail.URL
	if _, err := Export(context.Background(), c, Options{Queries: []string{"q"}}, dir); err != nil {
		t.Fatalf("should use stale cache: %v", err)
	}
	if c.staleSearches < 2 {
		t.Errorf("expected stale cache reuse, got %d stale searches", c.staleSearches)
	}
}

func TestCorruptCacheIsIgnoredAndRefetched(t *testing.T) {
	var hits int32
	srv := newServer(t, &hits)
	defer srv.Close()
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	defer os.Unsetenv("PUBMED_CACHE_DIR")

	if err := os.MkdirAll(filepath.Join(dir, "articles"), 0o700); err != nil {
		t.Fatal(err)
	}
	cachePath := filepath.Join(dir, "articles", "pmid-111.json")
	if err := os.WriteFile(cachePath, []byte("not-json"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Export(context.Background(), &Client{BaseURL: srv.URL, Email: "ops@example.org", MinGap: time.Millisecond}, Options{Queries: []string{"q"}}, dir); err != nil {
		t.Fatal(err)
	}
	if hits != 2 {
		t.Fatalf("expected esearch+efetch, got %d hits", hits)
	}
}

func TestCacheOnlyModeMissesAreRecorded(t *testing.T) {
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	_ = os.Setenv("PUBMED_CACHE_ONLY", "true")
	defer os.Unsetenv("PUBMED_CACHE_DIR")
	defer os.Unsetenv("PUBMED_CACHE_ONLY")

	cache, err := NewCache(dir, DefaultSearchCacheTTL, DefaultArticleCacheTTL, true, true, func(string, ...any) {})
	if err != nil {
		t.Fatal(err)
	}
	key := searchCacheKey("q", 20, 2015)
	if err := cache.PutSearch(key, "q", 20, 2015, []string{"111", "999"}); err != nil {
		t.Fatal(err)
	}
	if err := cache.PutArticle(Article{PMID: "111", Title: "T", Year: 2023, Sections: []Section{{Text: strings.Repeat("x ", 200)}}}); err != nil {
		t.Fatal(err)
	}

	var hits int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&hits, 1)
		t.Errorf("NCBI must not be called in cache-only mode")
	}))
	defer srv.Close()
	rep, err := Export(context.Background(), &Client{BaseURL: srv.URL, Email: "a@b.org", Cache: cache}, Options{Queries: []string{"q"}}, dir)
	if err != nil {
		t.Fatal(err)
	}
	if hits != 0 {
		t.Fatalf("cache-only made %d requests", hits)
	}
	if rep.NotFetched != 1 {
		t.Errorf("expected 1 not fetched, got %d", rep.NotFetched)
	}
	csv, _ := os.ReadFile(filepath.Join(dir, "_review.csv"))
	if !strings.Contains(string(csv), "999") || !strings.Contains(string(csv), "not fetched") {
		t.Errorf("missing row not recorded: %s", csv)
	}
}

func TestSearchCacheKeyChangesWithParameters(t *testing.T) {
	a := searchCacheKey("q", 20, 2015)
	b := searchCacheKey("q", 50, 2015)
	c := searchCacheKey("q", 20, 2020)
	if a == b || a == c || b == c {
		t.Error("cache key should differ with parameters")
	}
}

func TestCacheFilesDoNotContainSecrets(t *testing.T) {
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	defer os.Unsetenv("PUBMED_CACHE_DIR")
	cache, err := NewCache(dir, DefaultSearchCacheTTL, DefaultArticleCacheTTL, true, false, func(string, ...any) {})
	if err != nil {
		t.Fatal(err)
	}
	key := searchCacheKey("q", 20, 2015)
	if err := cache.PutSearch(key, "q", 20, 2015, []string{"111"}); err != nil {
		t.Fatal(err)
	}
	if err := cache.PutArticle(Article{PMID: "111", Title: "T"}); err != nil {
		t.Fatal(err)
	}
	for _, p := range []string{
		filepath.Join(dir, "searches", key+".json"),
		filepath.Join(dir, "articles", "pmid-111.json"),
	} {
		b, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		for _, secret := range []string{"SECRETKEY", "ops@example.org"} {
			if strings.Contains(string(b), secret) {
				t.Errorf("cache file %s contains %q", p, secret)
			}
		}
	}
}

// The files must be exactly what `advisor ingest` expects, and a run must not leave anything
// the loader would choke on (the review list is a .csv for that reason).
func TestExportedFilesLoadThroughTheCorpusParser(t *testing.T) {
	var hits int32
	srv := newServer(t, &hits)
	defer srv.Close()
	dir := t.TempDir()
	_ = os.Setenv("PUBMED_CACHE_DIR", dir)
	defer os.Unsetenv("PUBMED_CACHE_DIR")
	c := &Client{BaseURL: srv.URL, Email: "ops@example.org", MinGap: time.Millisecond}
	if _, err := Export(context.Background(), c, Options{Queries: []string{"q"}}, dir); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(filepath.Join(dir, "pmid-111.md"))
	doc, err := corpus.Parse(string(raw))
	if err != nil {
		t.Fatal(err)
	}
	if doc.Title != "PubMed: Reminders and PrEP adherence & stigma" || doc.Version != "PMID 111, 2023" || doc.Language != "en" {
		t.Errorf("doc %+v", doc)
	}
	if !strings.Contains(doc.Source, "https://pubmed.ncbi.nlm.nih.gov/111/") || !strings.Contains(doc.Source, "needs clinical review") {
		t.Errorf("source %q", doc.Source)
	}
	if !strings.HasPrefix(doc.Body, "Background: Short intro.") || len(corpus.Chunks(doc)) == 0 {
		t.Errorf("body %q", doc.Body)
	}
	if len(doc.Version) > 64 || len(doc.Title) > 255 {
		t.Error("too long for the table")
	}
}

func TestLongTitleIsCutToWhatTheTableHolds(t *testing.T) {
	md := ToMarkdown(Article{PMID: "1", Year: 2024, Title: strings.Repeat("ạ", 400), Sections: []Section{{Text: strings.Repeat("x ", 200)}}})
	doc, err := corpus.Parse(md)
	if err != nil || len([]rune(doc.Title)) > 255 {
		t.Fatalf("%v %d", err, len([]rune(doc.Title)))
	}
}

func TestRetriesOn429ThenGivesUpWithoutLeakingTheKey(t *testing.T) {
	var hits int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&hits, 1)
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	defer srv.Close()
	c := &Client{BaseURL: srv.URL, Email: "a@b.org", APIKey: "SECRETKEY", MinGap: time.Millisecond}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	_, err := c.Search(ctx, "x", 5, 0)
	if err == nil || hits != 4 {
		t.Fatalf("err=%v hits=%d", err, hits)
	}
	if strings.Contains(err.Error(), "SECRETKEY") {
		t.Error("API key in error text")
	}
}

func TestRefusesNonNumericPMIDs(t *testing.T) {
	c := &Client{BaseURL: "http://127.0.0.1:1"}
	if _, _, err := c.Fetch(context.Background(), []string{"123", "1;drop"}); err == nil {
		t.Error("accepted")
	}
}

func TestFromEnv(t *testing.T) {
	env := func(m map[string]string) func(string) string { return func(k string) string { return m[k] } }
	if _, _, err := FromEnv(env(nil)); err == nil {
		t.Error("email must be required")
	}
	if _, _, err := FromEnv(env(map[string]string{"NCBI_EMAIL": "nope"})); err == nil {
		t.Error("bad email accepted")
	}
	if _, _, err := FromEnv(env(map[string]string{"NCBI_EMAIL": "a@b.org", "PUBMED_MAX_PER_QUERY": "999"})); err == nil {
		t.Error("limit accepted")
	}
	f := filepath.Join(t.TempDir(), "q.txt")
	_ = os.WriteFile(f, []byte("# comment\n\nHIV AND PrEP\n  second  \n"), 0o600)
	c, o, err := FromEnv(env(map[string]string{"NCBI_EMAIL": "a@b.org", "NCBI_API_KEY": "k", "PUBMED_QUERIES_FILE": f, "PUBMED_MIN_YEAR": "2020"}))
	if err != nil || c.APIKey != "k" || o.MinYear != 2020 || len(o.Queries) != 2 || o.Queries[1] != "second" {
		t.Fatalf("%v %+v %+v", err, c, o)
	}
}

// The sample queries file shipped with the repo must stay the same as the built-in defaults.
func TestSampleQueriesFileMatchesDefaults(t *testing.T) {
	raw, err := os.ReadFile("../../corpus-sample/pubmed-queries.txt")
	if err != nil {
		t.Fatal(err)
	}
	got := ParseQueries(string(raw))
	if len(got) != len(DefaultQueries) {
		t.Fatalf("%d vs %d", len(got), len(DefaultQueries))
	}
	for i := range got {
		if got[i] != DefaultQueries[i] {
			t.Errorf("line %d differs", i)
		}
	}
}
