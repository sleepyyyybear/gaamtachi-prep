package webcrawl

import (
	"compress/gzip"
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
)

// Hard limits so one discovery run cannot grow without bound.
const (
	maxSitemapFiles = 300
	maxSitemapDepth = 3
	maxSitemapBytes = 20 << 20
)

type sitemapDoc struct {
	XMLName  xml.Name
	Sitemaps []struct {
		Loc string `xml:"loc"`
	} `xml:"sitemap"`
	URLs []struct {
		Loc string `xml:"loc"`
	} `xml:"url"`
}

// sitemapsInRobots returns the Sitemap: lines of a robots.txt body.
func sitemapsInRobots(s string) []string {
	var out []string
	for _, line := range strings.Split(s, "\n") {
		if i := strings.IndexByte(line, '#'); i >= 0 {
			line = line[:i]
		}
		if k, v, ok := strings.Cut(line, ":"); ok && strings.EqualFold(strings.TrimSpace(k), "sitemap") {
			if v = strings.TrimSpace(v); v != "" {
				out = append(out, v)
			}
		}
	}
	return out
}

// Discover lists page addresses a site itself publishes in its sitemaps, so a person can review
// the list and then run Crawl on part of it. It reads only robots.txt and the sitemap files the
// site names there (or /sitemap.xml when it names none); it never follows links in pages. It uses
// the same delay, jitter, host list and robots rules as Fetch, and drops addresses that are
// disallowed, on another host, or whose path marks news, a job, a price list and the like.
// max is the most addresses returned (0 means 500).
func (c *Crawler) Discover(ctx context.Context, site string, max int) ([]string, error) {
	if err := c.init(); err != nil {
		return nil, err
	}
	if max <= 0 {
		max = 500
	}
	su, err := url.Parse(site)
	if err != nil || (su.Scheme != "https" && su.Scheme != "http") || su.Host == "" {
		return nil, fmt.Errorf("%q is not an http(s) site address", site)
	}
	if !c.allowedHost(su.Hostname()) {
		return nil, fmt.Errorf("host %s is not on the allowed list", su.Hostname())
	}
	root := su.Scheme + "://" + su.Host
	rs, err := c.robotsFor(ctx, su)
	if err != nil {
		return nil, fmt.Errorf("robots.txt: %w", err)
	}
	maps := c.sitemapHints[root]
	if len(maps) == 0 {
		maps = []string{root + "/sitemap.xml"}
	}

	seen := map[string]bool{}
	var out []string
	files := 0
	var walk func(u string, depth int) error
	walk = func(u string, depth int) error {
		if files >= maxSitemapFiles || depth > maxSitemapDepth || len(out) >= max {
			return nil
		}
		pu, err := url.Parse(u)
		if err != nil || !c.allowedHost(pu.Hostname()) {
			c.Logf("sitemap ignored (other host): %s", u)
			return nil
		}
		if c.denied[pu.Host] >= 2 {
			return errors.New("site has refused us twice (403/429); stopped asking it")
		}
		files++
		resp, err := c.get(ctx, u)
		if err != nil {
			return err
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			c.Logf("sitemap %s: HTTP %d", u, resp.StatusCode)
			return nil
		}
		var r io.Reader = io.LimitReader(resp.Body, maxSitemapBytes)
		if strings.HasSuffix(strings.ToLower(pu.Path), ".gz") || resp.Header.Get("Content-Encoding") == "gzip" {
			if gr, err := gzip.NewReader(r); err == nil {
				defer gr.Close()
				r = gr
			}
		}
		body, err := io.ReadAll(r)
		if err != nil {
			return err
		}
		var d sitemapDoc
		if err := xml.Unmarshal(body, &d); err != nil {
			c.Logf("sitemap %s: not readable XML (%v)", u, err)
			return nil
		}
		for _, s := range d.Sitemaps {
			if err := walk(strings.TrimSpace(s.Loc), depth+1); err != nil {
				return err
			}
		}
		for _, e := range d.URLs {
			loc := strings.TrimSpace(e.Loc)
			lu, err := url.Parse(loc)
			if err != nil || seen[loc] || !c.allowedHost(lu.Hostname()) || !rs.allows(lu.EscapedPath()) {
				continue
			}
			seen[loc] = true
			if why := c.newsReason(loc, ""); why != "" {
				continue
			}
			if len(out) < max {
				out = append(out, loc)
			}
		}
		return nil
	}
	for _, m := range maps {
		if err := walk(m, 0); err != nil {
			return out, err
		}
	}
	return out, nil
}
