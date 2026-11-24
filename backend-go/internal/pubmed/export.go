package pubmed

import (
	"context"
	"encoding/csv"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"
)

// DefaultQueries are fixed, team-chosen searches. Nothing a user typed ever reaches them.
var DefaultQueries = []string{
	`("pre-exposure prophylaxis"[tiab] AND HIV[tiab]) AND (adherence[tiab] OR "missed dose"[tiab] OR "missed doses"[tiab])`,
	`("pre-exposure prophylaxis"[tiab] AND HIV[tiab]) AND ("on-demand"[tiab] OR "event-driven"[tiab] OR "2-1-1"[tiab] OR intermittent[tiab])`,
	`("pre-exposure prophylaxis"[tiab] AND HIV[tiab]) AND (tenofovir[tiab] AND (renal[tiab] OR kidney[tiab] OR "side effect*"[tiab] OR adverse[tiab]))`,
	`("pre-exposure prophylaxis"[tiab] AND HIV[tiab]) AND (injectable[tiab] OR cabotegravir[tiab] OR lenacapavir[tiab])`,
	`("pre-exposure prophylaxis"[tiab] AND HIV[tiab]) AND (stigma[tiab] OR disclosure[tiab] OR privacy[tiab])`,
	`("pre-exposure prophylaxis"[tiab] AND HIV[tiab]) AND (Vietnam[tiab] OR "Southeast Asia"[tiab])`,
	`("post-exposure prophylaxis"[tiab] AND HIV[tiab]) AND (72[tiab] OR initiation[tiab] OR adherence[tiab])`,
}

// DefaultTypes are the publication types worth reading: guidance and evidence summaries first,
// then trials. Letters, comments, editorials, news, case reports and preprints are left out.
var DefaultTypes = []string{
	"Practice Guideline", "Guideline", "Systematic Review", "Meta-Analysis",
	"Randomized Controlled Trial", "Review",
}

type Options struct {
	Queries       []string // default DefaultQueries
	MaxPerQuery   int      // default 20
	MaxTotal      int      // default 300: the most articles one run keeps
	MinYear       int      // default 2015
	Types         []string // default DefaultTypes; an article needs at least one
	MinAbstractCh int      // default 300 characters: shorter abstracts say too little to cite
	Logf          func(format string, args ...any)
}

func (o *Options) defaults() {
	if len(o.Queries) == 0 {
		o.Queries = DefaultQueries
	}
	if o.MaxPerQuery <= 0 {
		o.MaxPerQuery = 20
	}
	if o.MaxTotal <= 0 {
		o.MaxTotal = 300
	}
	if o.MinYear == 0 {
		o.MinYear = 2015
	}
	if len(o.Types) == 0 {
		o.Types = DefaultTypes
	}
	if o.MinAbstractCh <= 0 {
		o.MinAbstractCh = 300
	}
	if o.Logf == nil {
		o.Logf = func(string, ...any) {}
	}
}

// Reject says why an article is not kept ("" = keep it).
func (o Options) Reject(a Article) string {
	switch {
	case a.Retracted:
		return "retracted"
	case a.Language != "" && a.Language != "eng":
		return "not English"
	case a.Year != 0 && a.Year < o.MinYear:
		return "too old"
	case utf8.RuneCountInString(a.AbstractText()) < o.MinAbstractCh:
		return "no or short abstract"
	}
	for _, t := range a.PubTypes {
		for _, want := range o.Types {
			if strings.EqualFold(t, want) {
				return ""
			}
		}
	}
	return "publication type not in the list"
}

type Report struct {
	Found         int            // distinct PMIDs the searches returned
	Written       int            // review files written
	Rejected      map[string]int // reason -> count
	SearchHits    int            // searches served from fresh cache
	SearchMisses  int            // searches not in cache
	StaleSearches int            // stale searches refreshed or reused
	ArticleHits   int            // articles served from fresh/stale cache
	ArticleMisses int            // articles not in cache
	StaleArticles int            // stale articles reused or refreshed
	NotFetched    int            // PMIDs with no data available
}

// Export searches, fetches, filters and writes one review file per kept article, plus
// _review.csv listing everything seen (kept or not) so a reviewer can see what was left out.
// Existing pmid-*.md files in dir are overwritten with the current NCBI text; files the
// reviewer deleted come back on the next run, so keep a "do not use" list outside this folder
// or run export into a fresh folder.
func Export(ctx context.Context, c *Client, o Options, dir string) (rep Report, err error) {
	o.defaults()
	rep = Report{Rejected: map[string]int{}}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return rep, err
	}

	if c.Cache == nil {
		settings := envSettings(os.Getenv)
		cache, err := NewCache(settings.Dir, settings.SearchTTL, settings.ArticleTTL, settings.Enabled, settings.Only, func(f string, a ...any) { o.Logf(f, a...) })
		if err != nil {
			return rep, err
		}
		c.Cache = cache
	}
	defer func() {
		rep.SearchHits = c.searchHits
		rep.SearchMisses = c.searchMisses
		rep.StaleSearches = c.staleSearches
		rep.ArticleHits = c.articleHits
		rep.ArticleMisses = c.articleMisses
		rep.StaleArticles = c.staleArticles
		rep.NotFetched = c.notFetched
	}()

	seen := map[string]bool{}
	var ids []string
	for _, q := range o.Queries {
		got, err := c.Search(ctx, q, o.MaxPerQuery, o.MinYear)
		if err != nil {
			return rep, err
		}
		o.Logf("query returned %d", len(got))
		for _, id := range got {
			if !seen[id] && len(ids) < o.MaxTotal*2 {
				seen[id] = true
				ids = append(ids, id)
			}
		}
	}
	rep.Found = len(ids)

	var rows [][]string
	kept := 0
	for i := 0; i < len(ids); i += 100 {
		end := min(i+100, len(ids))
		arts, missing, err := c.Fetch(ctx, ids[i:end])
		if err != nil {
			return rep, err
		}
		for _, a := range arts {
			why := o.Reject(a)
			if why == "" && kept >= o.MaxTotal {
				why = "over the limit for one run"
			}
			rows = append(rows, []string{a.PMID, a.Title, strconv.Itoa(a.Year), a.Journal,
				strings.Join(a.PubTypes, "; "), "https://pubmed.ncbi.nlm.nih.gov/" + a.PMID + "/",
				map[bool]string{true: "kept", false: "left out: " + why}[why == ""]})
			if why != "" {
				rep.Rejected[why]++
				continue
			}
			if err := os.WriteFile(filepath.Join(dir, "pmid-"+a.PMID+".md"), []byte(ToMarkdown(a)), 0o644); err != nil {
				return rep, err
			}
			kept++
			rep.Written++
		}
		for _, id := range missing {
			url := "https://pubmed.ncbi.nlm.nih.gov/" + id + "/"
			rows = append(rows, []string{id, "", "", "", "", url, "left out: not fetched, not cached, PubMed unavailable"})
			rep.Rejected["left out: not fetched, not cached, PubMed unavailable"]++
		}
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i][0] < rows[j][0] })
	f, err := os.Create(filepath.Join(dir, "_review.csv")) // not .md/.txt, so ingest never loads it
	if err != nil {
		return rep, err
	}
	defer f.Close()
	w := csv.NewWriter(f)
	_ = w.Write([]string{"pmid", "title", "year", "journal", "types", "url", "decision"})
	_ = w.WriteAll(rows)
	w.Flush()
	return rep, w.Error()
}

// ToMarkdown renders an article in the corpus file format (see package corpus).
//
//   - title: "PubMed: <article title>". The model sees only the title as the passage label, so
//     the prefix tells it (and the person reading the citation) this is a study, not a guideline.
//   - version: "PMID n, year" (the citation shows it; it also keeps documents unique).
//   - source: where it came from, for the reviewer. Abstracts belong to their publishers: they
//     are indexed for retrieval and paraphrased, and a citation shows only title and PMID.
func ToMarkdown(a Article) string {
	title := "PubMed: " + oneLine(a.Title)
	if r := []rune(title); len(r) > 250 {
		title = string(r[:250])
	}
	version := "PMID " + a.PMID
	if a.Year > 0 {
		version += ", " + strconv.Itoa(a.Year)
	}
	src := "PubMed PMID " + a.PMID + " · https://pubmed.ncbi.nlm.nih.gov/" + a.PMID + "/"
	if a.Journal != "" {
		src += " · " + oneLine(a.Journal)
	}
	if a.DOI != "" {
		src += " · doi:" + a.DOI
	}
	src += " · research abstract, not a guideline; needs clinical review"
	var b strings.Builder
	fmt.Fprintf(&b, "---\ntitle: %s\nversion: %s\nlanguage: en\nsource: %s\ndoc_type: research\n---\n%s\n", title, version, src, a.AbstractText())
	return b.String()
}

func oneLine(s string) string { return strings.Join(strings.Fields(s), " ") }
