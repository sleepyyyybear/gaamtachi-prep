// Package webcrawl fetches a short, hand-picked list of public health pages and saves their text
// for a person to read and rewrite. It is deliberately not a general crawler:
//
//   - it only fetches the URLs you list (it follows no links),
//   - only on hosts you allow (the defaults are the hospital and ministry sites the team chose),
//   - it obeys robots.txt, identifies itself with a contact, and waits between requests (a base
//     delay plus a random jitter, so requests are spread out and never arrive in a steady burst),
//   - it skips hospital and community news (events, ceremonies, openings, promotions, jobs,
//     price lists) and keeps medical and health-education content; see NewsReason,
//   - it backs off when a site says so (429/503 with Retry-After) and stops asking a site that
//     answers 403 or 429 twice. It never tries to get around a block: no disguised browser
//     identity, no proxies, no CAPTCHA solving. If a site refuses, ask its owner for permission
//     or for the content, as the README explains.
//   - it writes ".raw" files, which `advisor ingest` and the seed loader never read.
//
// The pages belong to their publishers. The text is raw material for the team's own short notes
// (internal/seed/content), not something to load into the Advisor as it is.
package webcrawl

import (
	"context"
	"errors"
	"fmt"
	"html"
	"io"
	"math/rand"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"
)

// DefaultHosts are the sites the team picked: hospital libraries and legal-text sites that carry
// Ministry of Health decisions.
//
// The public hospitals (bachmai.gov.vn, choray.vn, nhidong.org.vn, tudu.com.vn, nhp.org.vn) are
// listed from general knowledge, not checked: confirm each address before relying on it, and add
// others (for example the Central Hospitals for Tropical Diseases or Dermatology) with
// CRAWL_ALLOW_HOSTS. A "www." form of any allowed host is allowed too.
var DefaultHosts = []string{
	"tamanhhospital.vn", "vinmec.com", "hoanmy.com", "benhnhietdoi.vn", "benhviennhandan115.com",
	"luatvietnam.vn", "caselaw.vn", "kcb.vn",
	"bachmai.gov.vn", "choray.vn", "nhidong.org.vn", "tudu.com.vn", "nhp.org.vn",
	// International public-health bodies, also listed from general knowledge (confirm each address
	// and its reuse terms before relying on it). WHO; United States; European Union;
	// Australia. Subdomains must be listed one by one.
	"who.int",
	"cdc.gov", "medlineplus.gov", "niaid.nih.gov", "fda.gov",
	"ecdc.europa.eu", "ema.europa.eu",
	"health.gov.au", "healthdirect.gov.au",
}

const botName = "GaamtachiResearchBot"

type Crawler struct {
	Contact   string        // URL or email shown to site owners, required
	Hosts     []string      // allowed hosts, default DefaultHosts
	Delay     time.Duration // least pause between requests to the same host, default 3s
	Jitter    time.Duration // random extra pause, 0 up to Jitter; default equal to Delay
	MaxBytes  int64         // per page, default 2 MB
	SkipWords []string      // extra lower-case title words that mark a page as news, besides the built-in list
	HTTP      *http.Client
	Logf      func(string, ...any)
	// Rand returns a number in [0,1); Sleep waits. Both exist so tests need not be slow or random.
	Rand      func() float64
	Sleep     func(context.Context, time.Duration) error
	robots    map[string]*rules
	lastFetch map[string]time.Time
	denied    map[string]int
	cooldown  map[string]time.Time
	// sitemapHints holds the Sitemap: lines found in each site's robots.txt, by scheme://host.
	sitemapHints map[string][]string
}

type Page struct {
	URL       string
	Title     string
	Text      string
	Retrieved time.Time
}

func (c *Crawler) init() error {
	if strings.TrimSpace(c.Contact) == "" {
		return errors.New("a contact (email or URL) is required so site owners can reach you")
	}
	if len(c.Hosts) == 0 {
		c.Hosts = DefaultHosts
	}
	if c.Delay == 0 {
		c.Delay = 3 * time.Second
	}
	if c.Jitter == 0 {
		c.Jitter = c.Delay
	}
	if c.Rand == nil {
		c.Rand = rand.Float64
	}
	if c.Sleep == nil {
		c.Sleep = func(ctx context.Context, d time.Duration) error {
			select {
			case <-time.After(d):
				return nil
			case <-ctx.Done():
				return ctx.Err()
			}
		}
	}
	if c.MaxBytes == 0 {
		c.MaxBytes = 2 << 20
	}
	if c.HTTP == nil {
		c.HTTP = &http.Client{Timeout: 30 * time.Second}
	}
	if c.Logf == nil {
		c.Logf = func(string, ...any) {}
	}
	if c.robots == nil {
		c.robots = map[string]*rules{}
		c.lastFetch = map[string]time.Time{}
		c.denied = map[string]int{}
		c.cooldown = map[string]time.Time{}
		c.sitemapHints = map[string][]string{}
	}
	return nil
}

func (c *Crawler) allowedHost(h string) bool {
	h = strings.TrimPrefix(strings.ToLower(h), "www.")
	for _, a := range c.Hosts {
		if strings.TrimPrefix(strings.ToLower(a), "www.") == h {
			return true
		}
	}
	return false
}

func (c *Crawler) get(ctx context.Context, u string) (*http.Response, error) {
	pu, _ := url.Parse(u)
	// Wait the base delay plus a random jitter since the last request to this host, and honour a
	// cooldown the site asked for.
	wait := time.Duration(0)
	if last, ok := c.lastFetch[pu.Host]; ok {
		gap := c.Delay + time.Duration(c.Rand()*float64(c.Jitter))
		wait = gap - time.Since(last)
	}
	if until, ok := c.cooldown[pu.Host]; ok {
		if w := time.Until(until); w > wait {
			wait = w
		}
	}
	if wait > 0 {
		if err := c.Sleep(ctx, wait); err != nil {
			return nil, err
		}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", botName+" (+"+c.Contact+")")
	req.Header.Set("Accept", "text/html,text/plain")
	resp, err := c.HTTP.Do(req)
	c.lastFetch[pu.Host] = time.Now()
	if err == nil {
		c.noteResponse(pu.Host, resp)
	}
	return resp, err
}

// noteResponse remembers when a site asks us to slow down or stop. We never retry around it.
func (c *Crawler) noteResponse(host string, resp *http.Response) {
	switch resp.StatusCode {
	case http.StatusTooManyRequests, http.StatusServiceUnavailable:
		d := 60 * time.Second
		if s, err := strconv.Atoi(strings.TrimSpace(resp.Header.Get("Retry-After"))); err == nil && s > 0 {
			d = time.Duration(s) * time.Second
		}
		if d > 10*time.Minute {
			d = 10 * time.Minute
		}
		c.cooldown[host] = time.Now().Add(d)
	}
	if resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusTooManyRequests {
		c.denied[host]++
	} else if resp.StatusCode == http.StatusOK {
		c.denied[host] = 0
	}
}

// Fetch downloads one page, after checking the host list and robots.txt.
func (c *Crawler) Fetch(ctx context.Context, raw string) (*Page, error) {
	if err := c.init(); err != nil {
		return nil, err
	}
	pu, err := url.Parse(raw)
	if err != nil || (pu.Scheme != "https" && pu.Scheme != "http") || pu.Host == "" {
		return nil, fmt.Errorf("%q is not an http(s) URL", raw)
	}
	if !c.allowedHost(pu.Hostname()) {
		return nil, fmt.Errorf("host %s is not on the allowed list", pu.Hostname())
	}
	if c.denied[pu.Host] >= 2 {
		return nil, errors.New("site has refused us twice (403/429); stopped asking it. Contact the site owner instead")
	}
	rs, err := c.robotsFor(ctx, pu)
	if err != nil {
		return nil, fmt.Errorf("robots.txt: %w", err)
	}
	if !rs.allows(pu.EscapedPath()) {
		return nil, errors.New("disallowed by robots.txt")
	}
	resp, err := c.get(ctx, raw)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, c.MaxBytes+1))
	if err != nil {
		return nil, err
	}
	if int64(len(body)) > c.MaxBytes {
		return nil, errors.New("page too large")
	}
	title, text := Extract(string(body))
	if why := c.newsReason(raw, title); why != "" {
		return nil, errors.New("skipped, looks like hospital or community news, not medical content (" + why + ")")
	}
	if len([]rune(text)) < 200 {
		return nil, errors.New("no readable text found")
	}
	return &Page{URL: raw, Title: title, Text: text, Retrieved: time.Now().UTC()}, nil
}

// --- news filter ---

// Path pieces that mark pages that are never medical content: jobs, offers, price lists,
// booking, doctor profiles, galleries, tenders, legal pages, accounts. Plain "tin-tuc" (news) is
// not here because some hospitals file health-education articles under it; titles decide those.
var skipPathWords = []string{
	// jobs, students, tenders
	"tuyen-dung", "tuyen-sinh", "tuyen-bac-si", "viec-lam", "careers", "dau-thau", "moi-thau", "thu-moi",
	// offers, prices, booking, shop
	"khuyen-mai", "khuyen-mai", "uu-dai", "bang-gia", "gia-dich-vu", "goi-kham", "dat-lich", "dang-ky-kham",
	"gio-hang", "dang-nhap", "dang-ky-tai-khoan", "voucher",
	// about, contact, doctors, departments, how-to-visit
	"lien-he", "gioi-thieu", "doi-ngu-bac-si", "doi-ngu-chuyen-gia", "gioi-thieu-bac-si", "co-so-vat-chat",
	"lich-lam-viec", "lich-kham", "quy-trinh-kham", "huong-dan-kham-benh", "so-do-benh-vien",
	// events, announcements, community, media
	"su-kien", "events", "thong-bao", "cong-dong", "tin-hoat-dong", "hoat-dong-cong-dong", "hoat-dong-benh-vien",
	"tin-tuc-su-kien", "bao-chi", "truyen-thong", "thong-cao-bao-chi", "thu-vien-anh", "thu-vien-video", "gallery",
	// legal and site pages
	"chinh-sach", "dieu-khoan", "sitemap", "quy-che",
}

// Words in a title that mark hospital or community news. Lower-case with Vietnamese accents; each
// is matched as whole words, so "lễ" does not hit "lễ" inside another word and "thăm" is not on
// the list because "thăm khám" is a health topic. Grouped so the next person can extend them.
var skipTitleWords = []string{
	// ceremonies, anniversaries, greetings
	"hưởng ứng", "chào mừng", "kỷ niệm", "lễ", "chúc mừng", "mừng xuân", "mừng đảng", "ngày hội", "gặp mặt",
	"tri ân", "tổng kết công tác", "tổng kết năm", "báo cáo kết quả hoạt động", "phát động", "đại hội",
	// openings, building, new sites
	"khai trương", "khánh thành", "khởi công", "động thổ", "ra mắt", "đưa vào hoạt động", "đi vào hoạt động",
	"thành lập", "chi nhánh", "cơ sở mới", "nâng cấp hệ thống", "chuyển đổi số", "phần mềm",
	// partnerships and agreements
	"ký kết", "hợp tác chiến lược", "hợp tác toàn diện", "hợp tác quốc tế", "bản ghi nhớ", "liên kết", "bắt tay", "mou", "memorandum",
	// awards, rankings, certificates
	"vinh danh", "giải thưởng", "khen thưởng", "bằng khen", "huân chương", "danh hiệu", "xếp hạng",
	"bình chọn", "đạt chứng nhận", "chứng nhận jci", "đạt chuẩn",
	// charity and outreach
	"từ thiện", "quyên góp", "tặng quà", "trao tặng", "thiện nguyện", "tình nguyện", "khám bệnh miễn phí",
	"khám miễn phí", "phát thuốc miễn phí", "đồng hành cùng", "mùa hè xanh", "về nguồn", "tặng sữa",
	// visits, leaders, people moves
	"đoàn công tác", "đón tiếp", "thăm và làm việc", "thăm và tặng", "làm việc với", "bộ trưởng",
	"thứ trưởng", "bổ nhiệm", "nhậm chức", "nghỉ hưu", "giám đốc bệnh viện",
	// conferences, training, competitions, shows
	"hội thảo", "hội nghị", "tập huấn", "tọa đàm", "giao lưu", "livestream", "talkshow", "hội thi",
	"cuộc thi", "giải chạy", "giải bóng", "văn nghệ", "hội diễn", "lễ tốt nghiệp", "khai giảng", "bế giảng",
	// promotions and commerce
	"ưu đãi", "khuyến mãi", "khuyến mại", "giảm giá", "combo", "voucher", "mua 1 tặng 1", "bốc thăm",
	"trúng thưởng", "quà tặng", "gói khám", "bảng giá", "đặt lịch",
	// recruitment, tenders, notices
	"tuyển dụng", "tuyển sinh", "tuyển bác sĩ", "thông báo tuyển", "đấu thầu", "mời thầu", "thư mời",
	"lịch nghỉ", "lịch làm việc", "thông báo nghỉ", "thay đổi giờ", "tạm ngưng khám", "tạm dừng khám",
	"chuyển địa điểm",
	// press and success stories about the hospital
	"họp báo", "thông cáo báo chí", "báo chí nói về", "lên sóng", "cứu sống", "kỳ tích",
	"phẫu thuật thành công", "thành công ca",
	// English, for bilingual pages
	"press release", "ceremony", "anniversary", "grand opening", "awarded", "signing", "partnership",
	"promotion", "discount", "recruitment", "career", "job opening", "charity", "livestream",
}

// hasPhrase reports whether phrase occurs in s with no letter or digit touching either end, so
// the match is on whole words.
func hasPhrase(s, phrase string) bool {
	for i := 0; i <= len(s)-len(phrase); {
		j := strings.Index(s[i:], phrase)
		if j < 0 {
			return false
		}
		start, end := i+j, i+j+len(phrase)
		okBefore, okAfter := true, true
		if start > 0 {
			r, _ := utf8.DecodeLastRuneInString(s[:start])
			okBefore = !unicode.IsLetter(r) && !unicode.IsDigit(r)
		}
		if end < len(s) {
			r, _ := utf8.DecodeRuneInString(s[end:])
			okAfter = !unicode.IsLetter(r) && !unicode.IsDigit(r)
		}
		if okBefore && okAfter {
			return true
		}
		_, size := utf8.DecodeRuneInString(s[start:])
		i = start + size
	}
	return false
}

// NewsReason says why a page looks like hospital or community news ("" when it does not). It
// looks at the address path and the title only, so it is cautious: an article about a disease
// is kept even if it mentions an event.
func NewsReason(rawURL, title string) string { return (&Crawler{}).newsReason(rawURL, title) }

func (c *Crawler) newsReason(rawURL, title string) string {
	if pu, err := url.Parse(rawURL); err == nil {
		low := strings.ToLower(pu.Path)
		for _, w := range skipPathWords {
			if strings.Contains(low, "/"+w) {
				return "address contains /" + w
			}
		}
	}
	t := strings.Join(strings.Fields(strings.ToLower(title)), " ")
	for _, w := range append(append([]string{}, skipTitleWords...), c.SkipWords...) {
		w = strings.ToLower(strings.TrimSpace(w))
		if w != "" && hasPhrase(t, w) {
			return "title contains \"" + w + "\""
		}
	}
	return ""
}

// --- robots.txt ---

type rules struct{ allow, disallow []string }

func (r *rules) allows(p string) bool {
	if p == "" {
		p = "/"
	}
	best, ok := -1, true
	for _, d := range r.disallow {
		if d != "" && strings.HasPrefix(p, d) && len(d) > best {
			best, ok = len(d), false
		}
	}
	for _, a := range r.allow {
		if a != "" && strings.HasPrefix(p, a) && len(a) >= best {
			best, ok = len(a), true
		}
	}
	return ok
}

func (c *Crawler) robotsFor(ctx context.Context, pu *url.URL) (*rules, error) {
	key := pu.Scheme + "://" + pu.Host
	if r, ok := c.robots[key]; ok {
		return r, nil
	}
	resp, err := c.get(ctx, key+"/robots.txt")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	r := &rules{}
	switch {
	case resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusGone:
		// no robots.txt: everything allowed
	case resp.StatusCode != http.StatusOK:
		// cannot tell: stay out
		r.disallow = []string{"/"}
	default:
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 512<<10))
		r = parseRobots(string(b))
		c.sitemapHints[key] = sitemapsInRobots(string(b))
	}
	c.robots[key] = r
	return r, nil
}

// parseRobots keeps the group that names this bot, else the "*" group.
func parseRobots(s string) *rules {
	type group struct {
		agents []string
		r      rules
	}
	var groups []*group
	var cur *group
	lastWasAgent := false
	for _, line := range strings.Split(s, "\n") {
		if i := strings.IndexByte(line, '#'); i >= 0 {
			line = line[:i]
		}
		k, v, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		k, v = strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
		switch k {
		case "user-agent":
			if !lastWasAgent || cur == nil {
				cur = &group{}
				groups = append(groups, cur)
			}
			cur.agents = append(cur.agents, strings.ToLower(v))
			lastWasAgent = true
			continue
		case "allow":
			if cur != nil {
				cur.r.allow = append(cur.r.allow, v)
			}
		case "disallow":
			if cur != nil {
				cur.r.disallow = append(cur.r.disallow, v)
			}
		}
		lastWasAgent = false
	}
	var star *rules
	for _, g := range groups {
		for _, a := range g.agents {
			if a != "*" && strings.Contains(strings.ToLower(botName), a) {
				r := g.r
				return &r
			}
			if a == "*" && star == nil {
				r := g.r
				star = &r
			}
		}
	}
	if star != nil {
		return star
	}
	return &rules{}
}

// --- text extraction ---

var (
	reDrop   = regexp.MustCompile(`(?is)<(script|style|noscript|nav|header|footer|aside|form|svg|iframe)\b.*?</(script|style|noscript|nav|header|footer|aside|form|svg|iframe)>`)
	reTitle  = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reMain   = regexp.MustCompile(`(?is)<(article|main)\b[^>]*>(.*)</(article|main)>`)
	reBlock  = regexp.MustCompile(`(?i)</?(p|div|br|li|ul|ol|h[1-6]|tr|table|section|blockquote)\b[^>]*>`)
	reTag    = regexp.MustCompile(`(?s)<[^>]+>`)
	reSpaces = regexp.MustCompile(`[ \t\f\v\x{a0}]+`)
	reLines  = regexp.MustCompile(`\n\s*\n+`)
)

// Extract returns the page title and its readable text. It prefers the <article> or <main>
// element, and drops scripts, menus, headers, footers and forms. It is a plain tag stripper:
// good enough to read and rewrite from, not a faithful copy.
func Extract(page string) (title, text string) {
	if m := reTitle.FindStringSubmatch(page); m != nil {
		title = strings.TrimSpace(html.UnescapeString(reTag.ReplaceAllString(m[1], "")))
	}
	body := reDrop.ReplaceAllString(page, " ")
	if m := reMain.FindStringSubmatch(body); m != nil {
		body = m[2]
	}
	body = reBlock.ReplaceAllString(body, "\n")
	body = reTag.ReplaceAllString(body, "")
	body = html.UnescapeString(body)
	lines := strings.Split(body, "\n")
	for i, l := range lines {
		lines[i] = strings.TrimSpace(reSpaces.ReplaceAllString(l, " "))
	}
	text = reLines.ReplaceAllString(strings.Join(lines, "\n"), "\n\n")
	return title, strings.TrimSpace(text)
}

// --- running a list ---

// ParseURLs reads one URL per line; blank lines and lines starting with # are skipped.
func ParseURLs(s string) []string {
	var out []string
	for _, l := range strings.Split(s, "\n") {
		l = strings.TrimSpace(l)
		if l != "" && !strings.HasPrefix(l, "#") {
			out = append(out, l)
		}
	}
	return out
}

var reSlug = regexp.MustCompile(`[^a-z0-9]+`)

func fileName(u string) string {
	pu, _ := url.Parse(u)
	s := strings.ToLower(pu.Hostname() + "-" + strings.Trim(pu.Path, "/"))
	s = strings.Trim(reSlug.ReplaceAllString(s, "-"), "-")
	if len(s) > 90 {
		s = s[:90]
	}
	return s + ".raw"
}

// Export fetches every URL and writes <dir>/<host>-<path>.raw. It returns how many files were
// written and a sorted list of "url: reason" for the pages it could not use.
func (c *Crawler) Export(ctx context.Context, urls []string, dir string) (int, []string, error) {
	if err := c.init(); err != nil {
		return 0, nil, err
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return 0, nil, err
	}
	var failed []string
	n := 0
	for _, u := range urls {
		if _, err := os.Stat(filepath.Join(dir, fileName(u))); err == nil {
			c.Logf("already saved, skipping %s", fileName(u))
			continue
		}
		pg, err := c.Fetch(ctx, u)
		if err != nil {
			c.Logf("skipped %s: %v", u, err)
			failed = append(failed, u+": "+err.Error())
			if ctx.Err() != nil {
				break
			}
			continue
		}
		out := fmt.Sprintf("SOURCE: %s\nTITLE: %s\nRETRIEVED: %s\nNOTICE: Raw text for a person to read and rewrite as a short note in their own words. The page belongs to its publisher; do not load this file into the Advisor. Not clinically reviewed.\n\n%s\n",
			pg.URL, pg.Title, pg.Retrieved.Format("2006-01-02"), pg.Text)
		if err := os.WriteFile(filepath.Join(dir, fileName(u)), []byte(out), 0o644); err != nil {
			return n, failed, err
		}
		n++
		c.Logf("saved %s", fileName(u))
	}
	sort.Strings(failed)
	return n, failed, nil
}
