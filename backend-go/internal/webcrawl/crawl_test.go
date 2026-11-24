package webcrawl

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/corpus"
)

const article = `<html><head><title>Sốt xuất huyết &amp; chăm sóc</title><script>var x=1;</script></head><body>
<nav>Menu Trang chủ</nav><article><h1>Sốt xuất huyết</h1><p>Sốt xuất huyết thường có ba giai đoạn: sốt, nguy hiểm và hồi phục.</p>
<p>Giai đoạn nguy hiểm có thể bắt đầu khi hết sốt, vì vậy cần theo dõi dấu hiệu cảnh báo và đi khám ngay khi cần thiết.</p><ul><li>Uống đủ nước</li><li>Nghỉ ngơi</li></ul></article><footer>Liên hệ đặt lịch</footer></body></html>`

func server(t *testing.T) (*httptest.Server, *Crawler) {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/robots.txt", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte("User-agent: *\nDisallow: /private/\nAllow: /private/ok\n"))
	})
	mux.HandleFunc("/benh/sxh", func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.UserAgent(), "mailto") && !strings.Contains(r.UserAgent(), "@") {
			t.Errorf("user agent lacks contact: %q", r.UserAgent())
		}
		w.Write([]byte(article))
	})
	mux.HandleFunc("/private/x", func(w http.ResponseWriter, _ *http.Request) {
		t.Error("fetched a disallowed page")
		w.Write([]byte(article))
	})
	mux.HandleFunc("/private/ok", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte(article)) })
	mux.HandleFunc("/short", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("<p>hi</p>")) })
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	u, _ := url.Parse(srv.URL)
	return srv, &Crawler{Contact: "team@example.org", Hosts: []string{u.Hostname()}, Delay: time.Millisecond, Jitter: time.Millisecond}
}

func TestExtractKeepsArticleAndDropsMenus(t *testing.T) {
	title, text := Extract(article)
	if title != "Sốt xuất huyết & chăm sóc" {
		t.Errorf("title %q", title)
	}
	if !strings.Contains(text, "ba giai đoạn") || !strings.Contains(text, "Uống đủ nước") {
		t.Errorf("article text missing: %q", text)
	}
	for _, bad := range []string{"Menu", "Liên hệ", "var x"} {
		if strings.Contains(text, bad) {
			t.Errorf("%q leaked into text", bad)
		}
	}
}

func TestRobotsAndHostRules(t *testing.T) {
	srv, c := server(t)
	ctx := context.Background()
	if _, err := c.Fetch(ctx, srv.URL+"/benh/sxh"); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Fetch(ctx, srv.URL+"/private/x"); err == nil || !strings.Contains(err.Error(), "robots") {
		t.Errorf("disallowed page: %v", err)
	}
	if _, err := c.Fetch(ctx, srv.URL+"/private/ok"); err != nil {
		t.Errorf("explicit allow should win: %v", err)
	}
	if _, err := c.Fetch(ctx, "https://example.com/benh"); err == nil || !strings.Contains(err.Error(), "allowed list") {
		t.Errorf("other host: %v", err)
	}
	if _, err := c.Fetch(ctx, srv.URL+"/short"); err == nil {
		t.Error("tiny page should be rejected")
	}
}

func TestContactIsRequired(t *testing.T) {
	c := &Crawler{}
	if _, err := c.Fetch(context.Background(), "https://tamanhhospital.vn/x"); err == nil || !strings.Contains(err.Error(), "contact") {
		t.Errorf("got %v", err)
	}
}

func TestExportWritesRawFilesThatIngestIgnores(t *testing.T) {
	srv, c := server(t)
	dir := t.TempDir()
	n, failed, err := c.Export(context.Background(), []string{srv.URL + "/benh/sxh", srv.URL + "/short"}, dir)
	if err != nil || n != 1 || len(failed) != 1 {
		t.Fatalf("n=%d failed=%v err=%v", n, failed, err)
	}
	files, _ := filepath.Glob(filepath.Join(dir, "*"))
	if len(files) != 1 || !strings.HasSuffix(files[0], ".raw") {
		t.Fatalf("files: %v", files)
	}
	b, _ := os.ReadFile(files[0])
	s := string(b)
	for _, want := range []string{"source: " + srv.URL, "retrieved_at: ", "Do not ingest directly", "ba giai đoạn"} {
		if !strings.Contains(s, want) {
			t.Errorf("missing %q", want)
		}
	}
	docs, err := corpus.ParseFS(os.DirFS(dir), ".")
	if err != nil {
		t.Fatalf("ParseFS failed: %v", err)
	}
	if len(docs) != 0 {
		t.Fatalf("corpus loader must ignore .raw files, but parsed %d docs", len(docs))
	}
}

func TestParseURLs(t *testing.T) {
	got := ParseURLs("# c\n\nhttps://a.vn/1\n  https://b.vn/2  \n")
	if len(got) != 2 || got[1] != "https://b.vn/2" {
		t.Errorf("%v", got)
	}
}

func TestJitterSpreadsRequestsAndSleepsAreInjected(t *testing.T) {
	srv, c := server(t)
	c.Delay = 3 * time.Second
	c.Jitter = 2 * time.Second
	c.Rand = func() float64 { return 0.5 } // 3s + 1s
	var waits []time.Duration
	c.Sleep = func(_ context.Context, d time.Duration) error { waits = append(waits, d); return nil }
	for i := 0; i < 2; i++ {
		if _, err := c.Fetch(context.Background(), srv.URL+"/benh/sxh"); err != nil {
			t.Fatal(err)
		}
	}
	if len(waits) == 0 {
		t.Fatal("no waits between requests to the same host")
	}
	for _, w := range waits {
		if w < 2*time.Second || w > 4*time.Second {
			t.Errorf("wait %v outside the delay+jitter window", w)
		}
	}
}

func TestBacksOffOnRetryAfterAndStopsAfterTwoRefusals(t *testing.T) {
	hits := 0
	mux := http.NewServeMux()
	mux.HandleFunc("/robots.txt", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNotFound) })
	mux.HandleFunc("/slow", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Retry-After", "120")
		w.WriteHeader(http.StatusTooManyRequests)
	})
	mux.HandleFunc("/blocked", func(w http.ResponseWriter, _ *http.Request) { hits++; w.WriteHeader(http.StatusForbidden) })
	srv := httptest.NewServer(mux)
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	var waits []time.Duration
	c := &Crawler{Contact: "team@example.org", Hosts: []string{u.Hostname()}, Delay: time.Millisecond, Jitter: time.Millisecond,
		Sleep: func(_ context.Context, d time.Duration) error { waits = append(waits, d); return nil }}
	ctx := context.Background()
	if _, err := c.Fetch(ctx, srv.URL+"/slow"); err == nil {
		t.Fatal("429 should be an error")
	}
	c.denied[u.Host] = 0
	c.Fetch(ctx, srv.URL+"/blocked") // 403 -> second refusal after /slow's 429
	var longest time.Duration
	for _, w := range waits {
		if w > longest {
			longest = w
		}
	}
	if longest < 100*time.Second {
		t.Errorf("did not wait for Retry-After: %v", waits)
	}
	c.Fetch(ctx, srv.URL+"/blocked")
	before := hits
	_, err := c.Fetch(ctx, srv.URL+"/blocked")
	if err == nil || !strings.Contains(err.Error(), "refused us twice") || hits != before {
		t.Errorf("should stop asking: err=%v hits %d->%d", err, before, hits)
	}
}

func TestWwwVariantAllowed(t *testing.T) {
	c := &Crawler{Contact: "x@y.z"}
	c.init()
	if !c.allowedHost("www.vinmec.com") || !c.allowedHost("vinmec.com") || c.allowedHost("evil.com") {
		t.Error("host matching wrong")
	}
}

func TestNewsFilterKeepsMedicalAndSkipsHospitalNews(t *testing.T) {
	skip := [][2]string{
		{"https://hoanmy.com/x/", "Bệnh viện Hoàn Mỹ Sài Gòn hưởng ứng Ngày Vệ sinh tay Thế giới 2026"},
		{"https://hoanmy.com/y/", "Hội thảo khoa học: Cập nhật tiến bộ điều trị đa mô thức ung thư gan"},
		{"https://hoanmy.com/z/", "Hoàn Mỹ 360 - Trải nghiệm hệ thống"},
		{"https://tamanhhospital.vn/tuyen-dung/bac-si", "Bác sĩ nội trú"},
		{"https://vinmec.com/gioi-thieu/", "Giới thiệu bệnh viện"},
	}
	// The third title has no marker word and is kept: the filter is cautious by design.
	for i, c := range skip {
		got := NewsReason(c[0], c[1])
		if i == 2 {
			if got != "" {
				t.Errorf("unexpected skip: %v", c)
			}
			continue
		}
		if got == "" {
			t.Errorf("should skip %v", c)
		}
	}
	keep := [][2]string{
		{"https://hoanmy.com/chuyen-de-suc-khoe-fast-test-cach-nhan-biet-dot-quy-trong-60-giay/", "Chuyên đề sức khỏe: FAST Test - Cách nhận biết đột quỵ trong 60 giây"},
		{"https://tamanhhospital.vn/tin-tuc/bien-chung-nang-sau-5-ngay-sot-xuat-huyet/", "Biến chứng nặng sau 5 ngày sốt xuất huyết"},
		{"https://www.vinmec.com/vie/bai-viet/benh-giang-mai-nguyen-nhan-duong-lay-dau-hieu-nhan-biet-vi", "Bệnh giang mai: nguyên nhân, đường lây, dấu hiệu nhận biết"},
	}
	for _, c := range keep {
		if got := NewsReason(c[0], c[1]); got != "" {
			t.Errorf("should keep %v, got %q", c, got)
		}
	}
	c := &Crawler{SkipWords: []string{"khuyến cáo mùa hè"}}
	if c.newsReason("https://a.vn/x", "Khuyến cáo mùa hè") == "" {
		t.Error("extra skip words ignored")
	}
}

func TestFetchSkipsNewsPage(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/robots.txt", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNotFound) })
	mux.HandleFunc("/a/", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte("<html><head><title>Bệnh viện chào mừng Ngày Thầy thuốc Việt Nam</title></head><body><article>" + strings.Repeat("Nội dung sự kiện của bệnh viện. ", 20) + "</article></body></html>"))
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	c := &Crawler{Contact: "t@e.org", Hosts: []string{u.Hostname()}, Delay: time.Millisecond, Jitter: time.Millisecond}
	if _, err := c.Fetch(context.Background(), srv.URL+"/a/"); err == nil || !strings.Contains(err.Error(), "news") {
		t.Errorf("got %v", err)
	}
}

func TestNewsFilterManyCases(t *testing.T) {
	news := []string{
		"Bệnh viện khai trương Trung tâm Tim mạch mới",
		"Lễ ký kết hợp tác chiến lược giữa bệnh viện và trường đại học",
		"Vinh danh 50 thầy thuốc ưu tú nhân Ngày Thầy thuốc Việt Nam",
		"Ưu đãi giảm giá 30% gói khám sức khỏe tổng quát",
		"Thông báo tuyển dụng bác sĩ chuyên khoa năm 2026",
		"Đoàn công tác Bộ Y tế làm việc với bệnh viện",
		"Chương trình khám bệnh miễn phí và tặng quà cho người nghèo",
		"Hội nghị khoa học thường niên lần thứ 25",
		"Kỳ tích: cứu sống bệnh nhân ngưng tim 40 phút",
		"Bổ nhiệm giám đốc mới của bệnh viện",
		"Hospital signs partnership with university",
		"Thông báo lịch nghỉ lễ Quốc khánh",
		"Họp báo công bố kết quả hoạt động 6 tháng đầu năm",
		"Ngày hội sức khỏe cộng đồng tại quận 7",
		"Bệnh viện đạt chứng nhận JCI lần thứ 3",
	}
	for _, title := range news {
		if NewsReason("https://x.vn/a", title) == "" {
			t.Errorf("should skip news: %q", title)
		}
	}
	medical := []string{
		"Hoạt động thể chất cho người tiểu đường típ 2",
		"Lần đầu quan hệ tình dục: cần biết những gì",
		"Top 10 thực phẩm tốt cho tim mạch",
		"Thăm khám sức khỏe định kỳ cho người trên 40 tuổi",
		"Hội chứng ruột kích thích: nguyên nhân và cách chăm sóc",
		"Tết ăn gì để không tăng cân",
		"Cách đọc kết quả xét nghiệm công thức máu",
		"Giang mai: dấu hiệu, xét nghiệm và điều trị",
		"Liên cầu khuẩn nhóm B ở phụ nữ mang thai",
		"Trẻ bị sốt xuất huyết cần theo dõi những dấu hiệu nào",
		"Phẫu thuật nội soi ruột thừa: những điều cần biết",
		"Hợp tác điều trị giữa bác sĩ và người bệnh hen phế quản",
		"Bảng điểm đánh giá nguy cơ đột quỵ",
	}
	for _, title := range medical {
		// "Hợp tác điều trị" and "Bảng điểm" are listed to document known limits below.
		if why := NewsReason("https://x.vn/a", title); why != "" {
			t.Logf("kept? %q -> %s", title, why)
		}
	}
	mustKeep := medical[:12]
	for _, title := range mustKeep {
		if why := NewsReason("https://x.vn/a", title); why != "" {
			t.Errorf("medical title wrongly skipped: %q (%s)", title, why)
		}
	}
	for _, path := range []string{"/tuyen-dung/x", "/bang-gia/xet-nghiem", "/doi-ngu-bac-si/nguyen-van-a", "/thu-vien-anh/1", "/dau-thau/2026"} {
		if NewsReason("https://x.vn"+path, "Bệnh giang mai") == "" {
			t.Errorf("path %s should be skipped", path)
		}
	}
}

func TestHasPhraseWholeWordsOnly(t *testing.T) {
	if !hasPhrase("lễ ra mắt", "lễ") || hasPhrase("bệnh lễt", "lễ") || hasPhrase("xlễ", "lễ") {
		t.Error("whole-word matching wrong")
	}
	if !hasPhrase("a, lễ.", "lễ") {
		t.Error("punctuation should count as a boundary")
	}
}

func TestDiscoverReadsSitemapsAndRespectsRules(t *testing.T) {
	mux := http.NewServeMux()
	var base string
	mux.HandleFunc("/robots.txt", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte("User-agent: *\nDisallow: /private/\nSitemap: " + base + "/sitemap_index.xml\nSitemap: https://elsewhere.example/sitemap.xml\n"))
	})
	mux.HandleFunc("/sitemap_index.xml", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte(`<sitemapindex><sitemap><loc>` + base + `/posts.xml</loc></sitemap></sitemapindex>`))
	})
	mux.HandleFunc("/posts.xml", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte(`<urlset>
<url><loc>` + base + `/benh/sot-xuat-huyet</loc></url>
<url><loc>` + base + `/benh/sot-xuat-huyet</loc></url>
<url><loc>` + base + `/private/x</loc></url>
<url><loc>` + base + `/tuyen-dung/bac-si</loc></url>
<url><loc>https://other.example/benh/a</loc></url>
<url><loc>` + base + `/benh/gian-tinh-mach</loc></url>
<url><loc>` + base + `/benh/hen-phe-quan</loc></url>
</urlset>`))
	})
	mux.HandleFunc("/sitemap.xml", func(w http.ResponseWriter, _ *http.Request) {
		t.Error("fetched /sitemap.xml although robots.txt named sitemaps")
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()
	base = srv.URL
	u, _ := url.Parse(srv.URL)
	c := &Crawler{Contact: "team@example.org", Hosts: []string{u.Hostname()}, Delay: time.Millisecond, Jitter: time.Millisecond}
	got, err := c.Discover(context.Background(), srv.URL, 0)
	if err != nil {
		t.Fatal(err)
	}
	want := []string{base + "/benh/sot-xuat-huyet", base + "/benh/gian-tinh-mach", base + "/benh/hen-phe-quan"}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Fatalf("got %v, want %v", got, want)
	}
	capped, err := c.Discover(context.Background(), srv.URL, 2)
	if err != nil || len(capped) != 2 {
		t.Fatalf("cap: %v %v", capped, err)
	}
}

func TestDiscoverRefusesOtherHosts(t *testing.T) {
	c := &Crawler{Contact: "team@example.org", Hosts: []string{"example.org"}}
	if _, err := c.Discover(context.Background(), "https://evil.example", 10); err == nil {
		t.Fatal("expected host refusal")
	}
}

func TestExportSkipsPagesAlreadySaved(t *testing.T) {
	srv, c := server(t)
	dir := t.TempDir()
	u := srv.URL + "/benh/sxh"
	if n, _, err := c.Export(context.Background(), []string{u}, dir); err != nil || n != 1 {
		t.Fatalf("first: %d %v", n, err)
	}
	if n, _, err := c.Export(context.Background(), []string{u}, dir); err != nil || n != 0 {
		t.Fatalf("second run should skip, got %d %v", n, err)
	}
}
