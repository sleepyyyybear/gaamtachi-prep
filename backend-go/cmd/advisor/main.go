// Command advisor is the Gaâmtachi Advisor backend.
//
//	advisor serve            run the HTTP API (default)
//	advisor pubmed <dir>     write PubMed abstracts to a folder for clinical review
//
// Database and corpus synchronization runs through data-pipeline/run-backend-sync-in-docker.sh.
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
	"syscall"
	"time"

	"github.com/gaamtachi/advisor/internal/accountstore"
	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/auth"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/flows"
	"github.com/gaamtachi/advisor/internal/httpapi"
	"github.com/gaamtachi/advisor/internal/llm"
	"github.com/gaamtachi/advisor/internal/observability"
	"github.com/gaamtachi/advisor/internal/pubmed"
	"github.com/gaamtachi/advisor/internal/search"
)

func main() {
	cmd := "serve"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	if err := run(ctx, cmd, os.Args[1:]); err != nil {
		command := "unknown"
		switch cmd {
		case "serve", "pubmed", "initdb", "migrate", "seed", "ingest":
			command = cmd
		}
		attrs := []any{"action", "command_execution", "command", command}
		attrs = append(attrs, observability.ErrorAttrs(err)...)
		slog.Error("fatal", attrs...)
		os.Exit(1)
	}
}

func run(ctx context.Context, cmd string, args []string) error {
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

	db, err := accountstore.Open(ctx, cfg)
	if err != nil {
		return err
	}
	defer db.Close()
	idx, err := search.New(search.Config{
		Host: cfg.QdrantHost, Port: cfg.QdrantPort, APIKey: cfg.QdrantAPIKey, TLS: cfg.QdrantTLS,
		Collection: cfg.QdrantCollection,
	})
	if err != nil {
		return fmt.Errorf("qdrant: %w", err)
	}
	defer idx.Close()

	switch cmd {
	case "serve":
		return serve(ctx, cfg, log, db, idx)
	default:
		return fmt.Errorf("unknown command %q", cmd)
	}
}

func serve(ctx context.Context, cfg *config.Config, log *slog.Logger, db accountstore.RuntimeStore, idx *search.Index) error {
	classifier, err := llm.BuildAdvisorClassifier(cfg)
	if err != nil {
		return err
	}
	g, _, queryService, rewriteService, embedService, rerankService, err := llm.BuildModels(ctx, cfg)
	if err != nil {
		return err
	}
	pipe := &advisor.Pipeline{
		Embed: embedService, Search: idx, Rewrite: rewriteService, Generate: queryService, Log: log,
		RetrieveK: cfg.RetrieveK, TopN: cfg.RerankTopN,
		RerankMinScore: cfg.RerankMinScore, GroundingMin: cfg.GroundingMinScore,
	}
	if rerankService != nil {
		pipe.Rerank = rerankService
	}
	asker := flows.Define(g, pipe)

	api := httpapi.New(httpapi.Options{
		Accounts: db, Asker: asker, Classifier: classifier,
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
		if err := db.Ping(c); err != nil {
			attrs := []any{"action", "readiness_check", "dependency", "account_store"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			log.Error("readiness check failed", attrs...)
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		if err := idx.Ping(c); err != nil {
			attrs := []any{"action", "readiness_check", "dependency", "search_index"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			log.Error("readiness check failed", attrs...)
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

func dailyCleanup(ctx context.Context, db accountstore.RuntimeStore, log *slog.Logger) {
	t := time.NewTicker(24 * time.Hour)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			if err := db.Cleanup(ctx); err != nil {
				attrs := []any{"action", "daily_account_cleanup"}
				attrs = append(attrs, observability.ErrorAttrs(err)...)
				log.Error("cleanup failed", attrs...)
			}
		}
	}
}

// pubmedExport searches PubMed with the team's fixed queries and writes review files into a
// folder. It does not touch the index: a clinician reviews the files before the Python backend
// sync runner loads the approved corpus. No user text is ever sent to NCBI.
func pubmedExport(ctx context.Context, args []string) error {
	if len(args) < 2 {
		return errors.New("usage: advisor pubmed <dir>   (then review the files and run the backend-sync Docker runner)")
	}
	c, opts, err := pubmed.FromEnv(os.Getenv)
	if err != nil {
		return err
	}
	log := slog.New(slog.NewJSONHandler(os.Stderr, nil))
	opts.Logf = func(event string, values ...any) {
		attrs := []any{"action", "pubmed_export", "event", event}
		hasError := false
		for _, value := range values {
			if err, ok := value.(error); ok {
				hasError = true
				attrs = append(attrs, observability.ErrorAttrs(err)...)
			} else if count, ok := value.(int); ok {
				attrs = append(attrs, "count", count)
			}
		}
		if hasError {
			log.Error("pubmed operation failed", attrs...)
		} else {
			log.Info("pubmed operation", attrs...)
		}
	}
	rep, err := pubmed.Export(ctx, c, opts, args[1])
	if err != nil {
		return err
	}
	log.Info("pubmed export finished", "found", rep.Found, "written", rep.Written, "left_out", rep.Rejected)
	log.Info("next: review the PubMed export (see _review.csv), remove what should not be used, then run backend-sync")
	return nil
}
