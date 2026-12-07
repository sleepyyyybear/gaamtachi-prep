// Command advisor is the Gaâmtachi Advisor backend.
//
//	advisor serve            run the HTTP API (default)
//	advisor initdb           create the MySQL database and application account, then apply migrations
//	advisor migrate          apply database migrations and create the Qdrant collection
//	advisor ingest [--force-reembed] <dir> load guideline files into MySQL and Qdrant
//	advisor seed [--force-reembed]         load built-in starter knowledge; initdb does this too
//	advisor pubmed <dir>     write PubMed abstracts to a folder for clinical review
package main

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/corpus"
	"github.com/gaamtachi/advisor/internal/flows"
	"github.com/gaamtachi/advisor/internal/httpapi"
	"github.com/gaamtachi/advisor/internal/llm"
	"github.com/gaamtachi/advisor/internal/pubmed"
	"github.com/gaamtachi/advisor/internal/search"
	"github.com/gaamtachi/advisor/internal/seed"
	"github.com/gaamtachi/advisor/internal/store"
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
		if len(args) == 0 {
			return errors.New("usage: advisor ingest [--force-reembed] <dir>")
		}
		paths, forceReembed, err := parseForceReembedArgs(args[1:], 1, "usage: advisor ingest [--force-reembed] <dir>")
		if err != nil {
			return err
		}
		_, _, _, _, embedService, _, err := llm.BuildModels(ctx, cfg)
		if err != nil {
			return err
		}
		l := &corpus.Loader{Catalog: db.Catalog(), Embed: embedService, Index: idx, ForceReembed: forceReembed,
			Logf: func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }}
		n, err := l.Run(ctx, paths[0])
		log.Info("ingest finished", "documents_loaded", n)
		return err
	case "seed":
		if len(args) == 0 {
			return errors.New("usage: advisor seed [--force-reembed]")
		}
		_, forceReembed, err := parseForceReembedArgs(args[1:], 0, "usage: advisor seed [--force-reembed]")
		if err != nil {
			return err
		}
		return loadSeed(ctx, cfg, log, db, idx, forceReembed)
	case "serve":
		return serve(ctx, cfg, log, db, idx)
	default:
		return fmt.Errorf("unknown command %q", cmd)
	}
}

func serve(ctx context.Context, cfg *config.Config, log *slog.Logger, db *store.Store, idx *search.Index) error {
	g, _, queryService, rewriteService, embedService, rerankService, err := llm.BuildModels(ctx, cfg)
	if err != nil {
		return err
	}
	pipe := &advisor.Pipeline{
		Embed: embedService, Search: idx, Generate: queryService, Log: log,
		RetrieveK: cfg.RetrieveK, TopN: cfg.RerankTopN,
		RerankMinScore: cfg.RerankMinScore, GroundingMin: cfg.GroundingMinScore,
	}
	if cfg.RewriteEnabled {
		pipe.Rewrite = rewriteService
	}
	if rerankService != nil {
		pipe.Rerank = rerankService
	}
	asker := flows.Define(g, pipe)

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
	httpAddr := net.JoinHostPort(cfg.HTTPHost, strconv.Itoa(cfg.HTTPPort))
	srv := &http.Server{
		Addr: httpAddr, Handler: api.Handler(),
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
	log.Info("listening", "addr", httpAddr, "env", cfg.AppEnv)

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
	if err := loadSeed(ctx, cfg, log, db, idx, false); err != nil {
		return fmt.Errorf("database is ready, but loading the starter knowledge failed (run `advisor seed` to retry): %w", err)
	}
	return nil
}

// loadSeed embeds the built-in documents and stores them like `advisor ingest` does: creates the
// Qdrant collection if needed, skips documents already loaded unchanged, replaces changed ones.
func loadSeed(ctx context.Context, cfg *config.Config, log *slog.Logger, db *store.Store, idx *search.Index, forceReembed bool) error {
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
	_, _, _, _, embedService, _, err := llm.BuildModels(ctx, cfg)
	if err != nil {
		return err
	}
	l := &corpus.Loader{Catalog: db.Catalog(), Embed: embedService, Index: idx, ForceReembed: forceReembed,
		Logf: func(f string, a ...any) { log.Info(fmt.Sprintf(f, a...)) }}
	n, err := l.RunDocs(ctx, docs)
	log.Info("seed finished", "documents_loaded", n, "documents_total", len(docs))
	return err
}

func parseForceReembedArgs(args []string, positionalCount int, usage string) ([]string, bool, error) {
	var positionals []string
	forceReembed := false
	for _, arg := range args {
		if arg == "--force-reembed" {
			forceReembed = true
			continue
		}
		if strings.HasPrefix(arg, "-") {
			return nil, false, fmt.Errorf("unknown option %q; %s", arg, usage)
		}
		positionals = append(positionals, arg)
	}
	if len(positionals) != positionalCount {
		return nil, false, errors.New(usage)
	}
	return positionals, forceReembed, nil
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
