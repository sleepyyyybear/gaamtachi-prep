// Command advisor is the Gaâmtachi Advisor backend.
//
//	advisor serve            run the HTTP API (default)
//	advisor initdb           create the MySQL database and application account, then apply migrations
//	advisor migrate          apply database migrations and create the Qdrant collection
//	advisor ingest <dir>     load guideline files into MySQL and Qdrant
//	advisor seed             load the built-in starter knowledge (internal/seed/content); initdb does this
//	                         too outside production, or in production when SEED_CONTENT=true
//	advisor pubmed <dir>     write PubMed abstracts to a folder for clinical review
//	advisor crawl <urls> <dir>  save the text of listed hospital/ministry pages as .md files as clean markdown
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
	"github.com/gaamtachi/advisor/internal/classifier"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/corpus"
	"github.com/gaamtachi/advisor/internal/flows"
	"github.com/gaamtachi/advisor/internal/httpapi"
	"github.com/gaamtachi/advisor/internal/llm"
	"github.com/gaamtachi/advisor/internal/pubmed"
	"github.com/gaamtachi/advisor/internal/rerank"
	"github.com/gaamtachi/advisor/internal/search"
	"github.com/gaamtachi/advisor/internal/seed"
	"github.com/gaamtachi/advisor/internal/store"
	"github.com/gaamtachi/advisor/internal/webcrawl"
)

func main() {
	cmd := "serve"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	if err := run(ctx, cmd, os.Args[1:]); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

func run(ctx context.Context, cmd string, args []string) error {
	if cmd == "initdb" {
		return initDB(ctx) // needs only the database settings, not the full configuration
	}
	if cmd == "pubmed" {
		return pubmedExport(ctx, args) // needs only NCBI_* settings; touches no database
	}
	if cmd == "crawl" {
		return crawlPages(ctx, args) // needs only CRAWL_* settings; touches no database
	}
	if cmd == "discover" {
		return discoverPages(ctx, args) // needs only CRAWL_* settings; touches no database
	}
	if cmd == "triage" {
		return triagePages(ctx, args) // runs local Dual-BERT triage; touches no database
	}
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	level := slog.LevelInfo
	if cfg.AppEnv == "development" {
		level = slog.LevelDebug
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, &slog.HandlerOptions{Level: level}))
	slog.SetDefault(log)

	db, err := store.Open(ctx, cfg.DatabaseURL, cfg.SessionTTL, cfg.AdvisorMonthCap)
	if err != nil {
		return fmt.Errorf("mysql: %w", err)
	}
	defer db.Close()
	idx, err := search.New(search.Config{
		Host: cfg.QdrantHost, Port: cfg.QdrantPort, APIKey: cfg.QdrantAPIKey, TLS: cfg.QdrantTLS,
		Collection: cfg.QdrantCollection, Dim: cfg.EmbedDim,
	})
	if err != nil {
		return fmt.Errorf("qdrant: %w", err)
	}
	defer idx.Close()

	switch cmd {
	case "migrate":
		if err := db.Migrate(ctx); err != nil {
			return err
		}
		return idx.Ensure(ctx)
	case "ingest":
		if len(args) < 2 {
			return errors.New("usage: advisor ingest <dir>")
		}
		models, err := llm.New(ctx, cfg)
		if err != nil {
			return err
		}
		l := &corpus.Loader{Catalog: db.Catalog(), Embed: models, Index: idx,
			Logf: func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }}
		n, err := l.Run(ctx, args[1])
		log.Info("ingest finished", "documents_loaded", n)
		return err
	case "seed":
		return loadSeed(ctx, cfg, log, db, idx)
	case "serve":
		return serve(ctx, cfg, log, db, idx)
	default:
		return fmt.Errorf("unknown command %q", cmd)
	}
}

func serve(ctx context.Context, cfg *config.Config, log *slog.Logger, db *store.Store, idx *search.Index) error {
	models, err := llm.New(ctx, cfg)
	if err != nil {
		return err
	}
	pipe := &advisor.Pipeline{
		Embed: models, Search: idx, Generate: models, Log: log,
		RetrieveK: cfg.RetrieveK, TopN: cfg.RerankTopN,
		RerankMinScore: cfg.RerankMinScore, GroundingMin: cfg.GroundingMinScore,
	}
	if cfg.RewriteEnabled {
		pipe.Rewrite = models
	}
	if cfg.RerankURL != "" {
		pipe.Rerank = &rerank.HTTPReranker{URL: cfg.RerankURL, APIKey: cfg.RerankAPIKey, Model: cfg.RerankModel, Style: cfg.RerankStyle}
	}
	asker := flows.Define(models.G, pipe)

	api := httpapi.New(httpapi.Options{
		Accounts: db, Asker: asker,
		Google: &auth.Verifier{
			JWKSURL: cfg.GoogleJWKSURL, Audiences: cfg.GoogleClientIDs, Nonce: auth.NonceEqual,
			Issuers: []string{"accounts.google.com", "https://accounts.google.com"},
		},
		Apple: &auth.Verifier{
			JWKSURL: cfg.AppleJWKSURL, Audiences: cfg.AppleClientIDs, Nonce: auth.NonceSHA256Hex,
			Issuers: []string{"https://appleid.apple.com"},
		},
		SubjectKey: cfg.IdentityHMACKey, SessionTTL: cfg.SessionTTL, AskTimeout: cfg.AdvisorTimeout,
		SignedDir: cfg.SignedFilesDir, TrustedProxies: cfg.TrustedProxies,
		RateAuth: cfg.RateAuthPerMin, RateAdvisor: cfg.RateAdvisorMin, RateIdentity: cfg.RateIdentityMin,
		Log: log,
	})
	srv := &http.Server{
		Addr: cfg.HTTPAddr, Handler: api.Handler(),
		ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 10 * time.Second,
		WriteTimeout: cfg.AdvisorTimeout + 5*time.Second, IdleTimeout: 60 * time.Second,
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		c, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		if db.Ping(c) != nil || idx.Ping(c) != nil {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	admin := &http.Server{Addr: cfg.AdminAddr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}

	go dailyCleanup(ctx, db, log)
	errc := make(chan error, 2)
	go func() { errc <- srv.ListenAndServe() }()
	go func() { errc <- admin.ListenAndServe() }()
	log.Info("listening", "addr", cfg.HTTPAddr, "env", cfg.AppEnv)

	select {
	case err := <-errc:
		return err
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	_ = admin.Shutdown(shutdown)
	return srv.Shutdown(shutdown)
}

func dailyCleanup(ctx context.Context, db *store.Store, log *slog.Logger) {
	t := time.NewTicker(24 * time.Hour)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			if err := db.Cleanup(ctx); err != nil {
				log.Error("cleanup failed")
			}
		}
	}
}

// initDB creates the database and the application account with the admin account, then applies
// the migrations with the application account from DATABASE_URL. It can be run again safely.
func initDB(ctx context.Context) error {
	dc, err := config.LoadDatabase()
	if err != nil {
		return err
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, nil))
	logf := func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }

	if err := store.InitDatabase(ctx, store.InitConfig{
		AdminDSN: dc.AdminURL, AppDSN: dc.URL, UserHost: dc.UserHost, Logf: logf,
	}); err != nil {
		return err
	}
	db, err := store.Open(ctx, dc.URL, time.Hour, 1)
	if err != nil {
		return fmt.Errorf("mysql (application account): %w", err)
	}
	defer db.Close()
	if err := db.Migrate(ctx); err != nil {
		return err
	}
	logf("database ready; run `advisor migrate` once to create the Qdrant collection")
	return seedAfterInit(ctx, logf)
}

// seedWanted decides whether initdb loads the starter knowledge. SEED_CONTENT=false/0 always
// skips; SEED_CONTENT=true/1 always loads; unset loads everywhere except production, because the
// seed is unreviewed draft text and a clinician must read it before real users can see it.
func seedWanted(appEnv, setting string) bool {
	switch strings.ToLower(strings.TrimSpace(setting)) {
	case "false", "0", "no":
		return false
	case "true", "1", "yes":
		return true
	}
	return appEnv != "production"
}

// seedAfterInit runs the seed as the last step of initdb. initdb itself only needs the database
// settings, so when the rest of the configuration (embedding model, Qdrant) is not there yet it
// skips with a message instead of failing; `advisor seed` can be run once it is.
func seedAfterInit(ctx context.Context, logf func(string, ...any)) error {
	cfg, err := config.Load()
	if err != nil {
		logf("seed skipped: full configuration not available yet; run `advisor seed` after configuring the model and Qdrant")
		return nil
	}
	if !seedWanted(cfg.AppEnv, os.Getenv("SEED_CONTENT")) {
		logf("seed skipped (production, or SEED_CONTENT is off); set SEED_CONTENT=true after clinical review, then run `advisor seed`")
		return nil
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, nil))
	db, err := store.Open(ctx, cfg.DatabaseURL, cfg.SessionTTL, cfg.AdvisorMonthCap)
	if err != nil {
		return fmt.Errorf("database is ready, but the seed could not open it (run `advisor seed` to retry): %w", err)
	}
	defer db.Close()
	idx, err := search.New(search.Config{
		Host: cfg.QdrantHost, Port: cfg.QdrantPort, APIKey: cfg.QdrantAPIKey, TLS: cfg.QdrantTLS,
		Collection: cfg.QdrantCollection, Dim: cfg.EmbedDim,
	})
	if err != nil {
		return fmt.Errorf("database is ready, but the seed could not reach Qdrant (run `advisor seed` to retry): %w", err)
	}
	defer idx.Close()
	if err := loadSeed(ctx, cfg, log, db, idx); err != nil {
		return fmt.Errorf("database is ready, but loading the starter knowledge failed (run `advisor seed` to retry): %w", err)
	}
	return nil
}

// loadSeed embeds the built-in documents and stores them like `advisor ingest` does: creates the
// Qdrant collection if needed, skips documents already loaded unchanged, replaces changed ones.
func loadSeed(ctx context.Context, cfg *config.Config, log *slog.Logger, db *store.Store, idx *search.Index) error {
	docs, err := seed.Docs()
	if err != nil {
		return err
	}
	if err := db.Migrate(ctx); err != nil {
		return err
	}
	if err := idx.Ensure(ctx); err != nil {
		return err
	}
	models, err := llm.New(ctx, cfg)
	if err != nil {
		return err
	}
	l := &corpus.Loader{Catalog: db.Catalog(), Embed: models, Index: idx,
		Logf: func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }}
	n, err := l.RunDocs(ctx, docs)
	log.Info("seed finished", "documents_loaded", n, "documents_total", len(docs))
	return err
}

// pubmedExport searches PubMed with the team's fixed queries and writes review files into a
// folder. It does not touch the index: a clinician reads the folder, deletes what should not be
// used, then `advisor ingest <dir>` loads the rest. No user text is ever sent to NCBI.
func pubmedExport(ctx context.Context, args []string) error {
	if len(args) < 2 {
		return errors.New("usage: advisor pubmed <dir>   (then review the files, then: advisor ingest <dir>)")
	}
	c, opts, err := pubmed.FromEnv(os.Getenv)
	if err != nil {
		return err
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, nil))
	opts.Logf = func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }
	rep, err := pubmed.Export(ctx, c, opts, args[1])
	if err != nil {
		return err
	}
	log.Info("pubmed export finished", "found", rep.Found, "written", rep.Written, "left_out", rep.Rejected)
	log.Info("next: have a clinician review " + args[1] + " (see _review.csv), delete what should not be used, then run ingest on it")
	return nil
}

// crawlerFromEnv builds the collector from the CRAWL_* settings.
func crawlerFromEnv() (*webcrawl.Crawler, error) {
	c := &webcrawl.Crawler{Contact: strings.TrimSpace(os.Getenv("CRAWL_CONTACT")), Hosts: append([]string{}, webcrawl.DefaultHosts...)}
	for _, h := range strings.Split(os.Getenv("CRAWL_ALLOW_HOSTS"), ",") {
		if h = strings.TrimSpace(h); h != "" {
			c.Hosts = append(c.Hosts, h)
		}
	}
	if v := strings.TrimSpace(os.Getenv("CRAWL_DELAY")); v != "" {
		d, err := time.ParseDuration(v)
		if err != nil || d < time.Second {
			return nil, errors.New("CRAWL_DELAY must be a duration of at least 1s, such as 3s")
		}
		c.Delay = d
	}
	for _, w := range strings.Split(os.Getenv("CRAWL_SKIP_WORDS"), ",") {
		if w = strings.TrimSpace(w); w != "" {
			c.SkipWords = append(c.SkipWords, strings.ToLower(w))
		}
	}
	if v := strings.TrimSpace(os.Getenv("CRAWL_JITTER")); v != "" {
		d, err := time.ParseDuration(v)
		if err != nil || d < 0 {
			return nil, errors.New("CRAWL_JITTER must be a duration such as 4s")
		}
		c.Jitter = d
	}
	return c, nil
}

// discoverPages lists the pages a site publishes in its own sitemaps and writes them to a file,
// one per line, for a person to read, trim and then pass to `advisor crawl`. It saves no page text.
//
//	CRAWL_MAX_URLS  most addresses to list, default 500, at most 5000
func discoverPages(ctx context.Context, args []string) error {
	if len(args) < 3 {
		return errors.New("usage: advisor discover <site, for example https://vinmec.com> <urls-file>")
	}
	max := 500
	if v := strings.TrimSpace(os.Getenv("CRAWL_MAX_URLS")); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < 1 || n > 5000 {
			return errors.New("CRAWL_MAX_URLS must be a number from 1 to 5000")
		}
		max = n
	}
	c, err := crawlerFromEnv()
	if err != nil {
		return err
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, nil))
	c.Logf = func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }
	urls, err := c.Discover(ctx, args[1], max)
	if err != nil && len(urls) == 0 {
		return err
	}
	if err != nil {
		log.Warn("discovery stopped early", "error", err.Error())
	}
	text := "# Pages listed by " + args[1] + " in its sitemaps. Read and trim this list, then: advisor crawl " + args[2] + " <dir>\n" + strings.Join(urls, "\n") + "\n"
	if werr := os.WriteFile(args[2], []byte(text), 0o644); werr != nil {
		return werr
	}
	log.Info("discovery finished", "listed", len(urls), "file", args[2])
	return nil
}

// crawlPages saves the text of a hand-picked list of pages as .md files (clean markdown, review before ingest
// or the seed) for a person to read and rewrite as a short note in internal/seed/content.
//
//	CRAWL_CONTACT     email or URL sent to site owners in the User-Agent (required)
//	CRAWL_DELAY       least pause between requests to a site, default 3s (at least 1s)
//	CRAWL_SKIP_WORDS  optional comma-separated extra title words that mark a page as news to skip
//	CRAWL_JITTER      random extra pause of 0 up to this much, default equal to CRAWL_DELAY
//	CRAWL_ALLOW_HOSTS optional comma-separated extra hosts to allow
func crawlPages(ctx context.Context, args []string) error {
	if len(args) < 3 {
		return errors.New("usage: advisor crawl <urls-file> <dir>   (one URL per line; then rewrite what you need into internal/seed/content)")
	}
	raw, err := os.ReadFile(args[1])
	if err != nil {
		return err
	}
	urls := webcrawl.ParseURLs(string(raw))
	if len(urls) == 0 {
		return errors.New("the URL file has no URLs")
	}
	c, err := crawlerFromEnv()
	if err != nil {
		return err
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, nil))
	c.Logf = func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }
	n, failed, err := c.Export(ctx, urls, args[2])
	if err != nil {
		return err
	}
	log.Info("crawl finished", "saved", n, "skipped", len(failed))
	for _, f := range failed {
		log.Warn("skipped", "page", f)
	}
	log.Info("next: review each .md file in " + args[2] + " or run: advisor triage " + args[2] + " <clean-dir>")
	return nil
}

// triagePages runs the multi-stage cascade triage and cleaner on a directory of Markdown documents.
// Stage 1 & 2: Instant structural link-density gating and Classical NLP medical lexicon scoring.
// Stage 3: Dual-BERT (PhoBERT + PubMedBERT) semantic verification for gray-zone borderline documents.
func triagePages(ctx context.Context, args []string) error {
	if len(args) < 3 {
		return errors.New("usage: advisor triage <input-dir> <output-dir>")
	}
	pipe, err := classifier.NewPipeline()
	if err != nil {
		return err
	}
	_, err = pipe.RunCascade(ctx, args[1], args[2], os.Stdout)
	return err
}
