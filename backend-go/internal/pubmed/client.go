// Package pubmed reads research abstracts from PubMed (NCBI E-utilities) so a person can review
// them before moving approved files into the Python backend-sync input.
//
// Two rules shape this package.
//
//  1. It runs only on the operator's command (`advisor pubmed <dir>`), never while answering a
//     question. A user's question is never sent to NCBI or anywhere else: the queries below are
//     fixed text chosen by the team. That keeps the spec's promise that nothing about a question
//     leaves the service.
//  2. It writes review files, not the index. PubMed holds studies, not Vietnamese national
//     guidance, and an abstract can be out of date or about another population. A clinician
//     reads the list, deletes what should not be used, and only then runs backend sync (OPEN-6).
package pubmed

import (
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"html"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const DefaultBaseURL = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils"

// Client talks to the E-utilities. NCBI asks every tool to identify itself (tool and email) and
// allows 3 requests a second, or 10 with an API key; the client keeps under that.
type Client struct {
	BaseURL string // default DefaultBaseURL; tests point it at a local server
	Tool    string // default "gaamtachi-advisor"
	Email   string // contact address NCBI can reach (recommended by NCBI)
	APIKey  string
	HTTP    *http.Client
	// MinGap is the pause between requests. Default 350 ms, or 110 ms with an API key.
	MinGap time.Duration
	// Cache is optional; when nil PubMed requests are made on every run.
	Cache *Cache

	last time.Time

	searchHits    int
	searchMisses  int
	staleSearches int
	articleHits   int
	articleMisses int
	staleArticles int
	notFetched    int
}

type Article struct {
	PMID      string
	Title     string
	Sections  []Section // abstract, in order; one unlabeled section for a plain abstract
	Journal   string
	Year      int
	DOI       string
	Language  string // as NCBI gives it, e.g. "eng"
	PubTypes  []string
	Retracted bool
}

type Section struct{ Label, Text string }

// AbstractText joins the sections the way they read: "Label: text".
func (a Article) AbstractText() string {
	var parts []string
	for _, s := range a.Sections {
		if s.Label != "" {
			parts = append(parts, s.Label+": "+s.Text)
		} else {
			parts = append(parts, s.Text)
		}
	}
	return strings.Join(parts, "\n\n")
}

func (c *Client) base() string {
	if c.BaseURL != "" {
		return strings.TrimRight(c.BaseURL, "/")
	}
	return DefaultBaseURL
}

func (c *Client) common(v url.Values) {
	tool := c.Tool
	if tool == "" {
		tool = "gaamtachi-advisor"
	}
	v.Set("tool", tool)
	if c.Email != "" {
		v.Set("email", c.Email)
	}
	if c.APIKey != "" {
		v.Set("api_key", c.APIKey)
	}
}

func (c *Client) gap() time.Duration {
	if c.MinGap > 0 {
		return c.MinGap
	}
	if c.APIKey != "" {
		return 110 * time.Millisecond
	}
	return 350 * time.Millisecond
}

const maxBody = 25 << 20

// do sends one request, pacing and retrying politely: a 429 or 5xx is retried up to three
// times with growing waits (or the server's Retry-After); anything else fails at once.
func (c *Client) do(ctx context.Context, method, path string, v url.Values) ([]byte, error) {
	hc := c.HTTP
	if hc == nil {
		hc = &http.Client{Timeout: 60 * time.Second}
	}
	var lastErr error
	for attempt := 0; attempt < 4; attempt++ {
		if wait := time.Until(c.last.Add(c.gap())); wait > 0 {
			select {
			case <-time.After(wait):
			case <-ctx.Done():
				return nil, ctx.Err()
			}
		}
		var req *http.Request
		var err error
		if method == http.MethodPost {
			req, err = http.NewRequestWithContext(ctx, method, c.base()+path, strings.NewReader(v.Encode()))
			if err == nil {
				req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			}
		} else {
			req, err = http.NewRequestWithContext(ctx, method, c.base()+path+"?"+v.Encode(), nil)
		}
		if err != nil {
			return nil, err
		}
		c.last = time.Now()
		resp, err := hc.Do(req)
		if err != nil {
			// The error text can hold the request URL, which carries the API key: report the kind only.
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			lastErr = errors.New("pubmed: request failed")
		} else {
			body, rerr := io.ReadAll(io.LimitReader(resp.Body, maxBody+1))
			resp.Body.Close()
			switch {
			case rerr != nil:
				lastErr = errors.New("pubmed: reading the response failed")
			case len(body) > maxBody:
				return nil, errors.New("pubmed: response too large")
			case resp.StatusCode == http.StatusOK:
				return body, nil
			case resp.StatusCode == http.StatusTooManyRequests || resp.StatusCode >= 500:
				lastErr = fmt.Errorf("pubmed: server answered %d", resp.StatusCode)
				if s, err := strconv.Atoi(resp.Header.Get("Retry-After")); err == nil && s > 0 && s <= 30 {
					c.last = time.Now().Add(time.Duration(s) * time.Second)
				}
			default:
				return nil, fmt.Errorf("pubmed: server answered %d", resp.StatusCode)
			}
		}
		c.last = c.last.Add(time.Duration(attempt) * time.Second)
	}
	return nil, lastErr
}

// Search returns up to max PMIDs for a PubMed query, newest-relevant first, published in or
// after minYear (0 = any year). Fresh search cache entries are returned without calling NCBI;
// stale entries are refreshed and fall back to the cached value when NCBI is unavailable.
func (c *Client) Search(ctx context.Context, term string, max, minYear int) ([]string, error) {
	key := ""
	if c.Cache != nil && c.Cache.enabled {
		key = searchCacheKey(term, max, minYear)
		pmids, ok, stale := c.Cache.GetSearch(key)
		if ok {
			if !stale {
				c.searchHits++
				return pmids, nil
			}
			// Stale: attempt a refresh, fall back to the cached value on failure.
			c.staleSearches++
		} else {
			c.searchMisses++
		}
	}

	pmids, err := c.doSearch(ctx, term, max, minYear)
	if err != nil {
		if c.Cache != nil && c.Cache.enabled {
			if pmids, ok, _ := c.Cache.GetSearch(key); ok {
				c.Cache.logf("pubmed: using stale search cache for %q", term)
				c.staleSearches++
				return pmids, nil
			}
			if c.Cache.only {
				return nil, errors.New("pubmed: no cached search result")
			}
		}
		return nil, err
	}

	if c.Cache != nil && c.Cache.enabled {
		entry := cacheSearchEntry{
			Schema:    cacheSchemaVersion,
			FetchedAt: time.Now().UTC().Format(time.RFC3339),
		}
		entry.Search.Term = term
		entry.Search.Max = max
		entry.Search.MinYear = minYear
		entry.PMIDs = pmids
		if err := c.Cache.PutSearch(key, term, max, minYear, pmids); err != nil {
			c.Cache.logf("pubmed: failed to write search cache: %v", err)
		}
	}
	return pmids, nil
}

// doSearch performs the network esearch request.
func (c *Client) doSearch(ctx context.Context, term string, max, minYear int) ([]string, error) {
	v := url.Values{}
	c.common(v)
	v.Set("db", "pubmed")
	v.Set("term", term)
	v.Set("retmode", "json")
	v.Set("retmax", strconv.Itoa(max))
	v.Set("sort", "relevance")
	if minYear > 0 {
		v.Set("datetype", "pdat")
		v.Set("mindate", strconv.Itoa(minYear))
		v.Set("maxdate", "3000")
	}
	body, err := c.do(ctx, http.MethodGet, "/esearch.fcgi", v)
	if err != nil {
		return nil, err
	}
	var r struct {
		E struct {
			IDs []string `json:"idlist"`
			Err string   `json:"ERROR"`
		} `json:"esearchresult"`
	}
	if err := json.Unmarshal(body, &r); err != nil {
		return nil, errors.New("pubmed: search answer is not JSON")
	}
	if r.E.Err != "" {
		return nil, errors.New("pubmed: the search was refused (check the query syntax)")
	}
	return r.E.IDs, nil
}

// Fetch returns the articles for PMIDs, the PMIDs that could not be obtained, and an error.
// Ask for at most 200 PMIDs at a time. Cached articles are returned without calling NCBI; only
// missing or stale PMIDs are fetched. On a partial network failure the cached subset is returned
// with the missing PMIDs, so Export can record them in _review.csv rather than aborting the run.
func (c *Client) Fetch(ctx context.Context, pmids []string) ([]Article, []string, error) {
	if len(pmids) == 0 {
		return nil, nil, nil
	}
	for _, id := range pmids {
		if _, err := strconv.ParseUint(id, 10, 64); err != nil {
			return nil, nil, errors.New("pubmed: a PMID is not a number")
		}
	}

	var result []Article
	var missing []string

	if c.Cache != nil && c.Cache.enabled {
		for _, id := range pmids {
			art, ok, stale := c.Cache.GetArticle(id)
			if ok {
				if stale {
					c.staleArticles++
					c.Cache.logf("pubmed: stale article cache for PMID %s", id)
				}
				result = append(result, art)
				c.articleHits++
				continue
			}
			c.articleMisses++
			missing = append(missing, id)
		}
	} else {
		missing = append(missing, pmids...)
	}

	cacheOnly := c.Cache != nil && c.Cache.only
	if len(missing) > 0 && !cacheOnly {
		fetched, err := c.doFetch(ctx, missing)
		if err != nil {
			if len(result) == 0 {
				return nil, missing, err
			}
			c.notFetched += len(missing)
			return result, missing, nil
		}
		for _, a := range fetched {
			result = append(result, a)
			if c.Cache != nil && c.Cache.enabled {
				if err := c.Cache.PutArticle(a); err != nil {
					c.Cache.logf("pubmed: failed to write article cache for PMID %s: %v", a.PMID, err)
				}
			}
		}
	} else if len(missing) > 0 {
		c.notFetched += len(missing)
	}

	return result, missing, nil
}

// doFetch performs the network efetch request for at most 200 PMIDs.
func (c *Client) doFetch(ctx context.Context, pmids []string) ([]Article, error) {
	v := url.Values{}
	c.common(v)
	v.Set("db", "pubmed")
	v.Set("id", strings.Join(pmids, ","))
	v.Set("retmode", "xml")
	body, err := c.do(ctx, http.MethodPost, "/efetch.fcgi", v)
	if err != nil {
		return nil, err
	}
	return ParseArticles(body)
}

// ---- XML -------------------------------------------------------------------------------

type xText struct {
	Inner string `xml:",innerxml"`
}

var tagRE = regexp.MustCompile(`<[^>]*>`)

// text removes inline markup (<i>, <sub> ...) and decodes entities, then squeezes spaces.
func (t xText) text() string {
	s := tagRE.ReplaceAllString(t.Inner, "")
	return strings.Join(strings.Fields(html.UnescapeString(s)), " ")
}

type xSet struct {
	Articles []struct {
		Citation struct {
			PMID    string `xml:"PMID"`
			Article struct {
				Title    xText `xml:"ArticleTitle"`
				Abstract struct {
					Texts []struct {
						Label string `xml:"Label,attr"`
						Inner string `xml:",innerxml"`
					} `xml:"AbstractText"`
				} `xml:"Abstract"`
				Journal struct {
					Title string `xml:"Title"`
					Issue struct {
						Date struct {
							Year string `xml:"Year"`
							Med  string `xml:"MedlineDate"`
						} `xml:"PubDate"`
					} `xml:"JournalIssue"`
				} `xml:"Journal"`
				Langs []string `xml:"Language"`
				Types []string `xml:"PublicationTypeList>PublicationType"`
				ELoc  []struct {
					Type string `xml:"EIdType,attr"`
					ID   string `xml:",chardata"`
				} `xml:"ELocationID"`
			} `xml:"Article"`
			Corrections []struct {
				Ref string `xml:"RefType,attr"`
			} `xml:"CommentsCorrectionsList>CommentsCorrections"`
		} `xml:"MedlineCitation"`
		Data struct {
			IDs []struct {
				Type string `xml:"IdType,attr"`
				ID   string `xml:",chardata"`
			} `xml:"ArticleIdList>ArticleId"`
		} `xml:"PubmedData"`
	} `xml:"PubmedArticle"`
}

var yearRE = regexp.MustCompile(`(19|20)\d{2}`)

// ParseArticles reads an efetch XML answer. Books and other record kinds are ignored.
func ParseArticles(data []byte) ([]Article, error) {
	var set xSet
	if err := xml.Unmarshal(data, &set); err != nil {
		return nil, errors.New("pubmed: the article answer is not valid XML")
	}
	var out []Article
	for _, x := range set.Articles {
		c := x.Citation
		a := Article{
			PMID:     strings.TrimSpace(c.PMID),
			Title:    c.Article.Title.text(),
			Journal:  strings.Join(strings.Fields(c.Article.Journal.Title), " "),
			PubTypes: c.Article.Types,
		}
		if len(c.Article.Langs) > 0 {
			a.Language = strings.ToLower(strings.TrimSpace(c.Article.Langs[0]))
		}
		d := c.Article.Journal.Issue.Date
		if y, err := strconv.Atoi(strings.TrimSpace(d.Year)); err == nil {
			a.Year = y
		} else if m := yearRE.FindString(d.Med); m != "" {
			a.Year, _ = strconv.Atoi(m)
		}
		for _, l := range c.Article.ELoc {
			if strings.EqualFold(l.Type, "doi") {
				a.DOI = strings.TrimSpace(l.ID)
			}
		}
		if a.DOI == "" {
			for _, id := range x.Data.IDs {
				if strings.EqualFold(id.Type, "doi") {
					a.DOI = strings.TrimSpace(id.ID)
				}
			}
		}
		for _, t := range c.Article.Abstract.Texts {
			if s := (xText{Inner: t.Inner}).text(); s != "" {
				a.Sections = append(a.Sections, Section{Label: titleCase(t.Label), Text: s})
			}
		}
		for _, t := range a.PubTypes {
			if strings.Contains(strings.ToLower(t), "retract") {
				a.Retracted = true
			}
		}
		for _, k := range c.Corrections {
			if k.Ref == "RetractionIn" {
				a.Retracted = true
			}
		}
		if strings.HasPrefix(strings.ToLower(a.Title), "retracted") {
			a.Retracted = true
		}
		if a.PMID != "" {
			out = append(out, a)
		}
	}
	return out, nil
}

func titleCase(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	low := strings.ToLower(s)
	return strings.ToUpper(low[:1]) + low[1:]
}
