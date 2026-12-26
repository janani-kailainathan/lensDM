// Command api runs the lensDM backend in one small process.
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
	"syscall"
	"time"

	"github.com/go-chi/chi/v5/middleware"

	"lensdm/internal/admin"
	"lensdm/internal/auth"
	"lensdm/internal/chat"
	"lensdm/internal/config"
	"lensdm/internal/connections"
	"lensdm/internal/database"
	"lensdm/internal/export"
	"lensdm/internal/jobs"
	"lensdm/internal/live"
	"lensdm/internal/matching"
	"lensdm/internal/plans"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/secret"
	"lensdm/internal/storage"
	"lensdm/internal/verification"
	"lensdm/internal/website"
)

const requestTimeout = 10 * time.Second

// version is the commit this was built from, set by the Dockerfile.
var version = "dev"

func main() {
	if len(os.Args) == 2 && os.Args[1] == "health" { // used by Docker, whose image has no curl
		if err := checkHealth(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if err := run(); err != nil {
		slog.Error("server exited with error", "error", err)
		os.Exit(1)
	}
}

func checkHealth() error {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	client := http.Client{Timeout: 4 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + port + "/healthz")
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("status %d", resp.StatusCode)
	}
	return nil
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	logger := newLogger(cfg.LogLevel)
	slog.SetDefault(logger)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	// --- Infrastructure -----------------------------------------------------
	pool, err := database.NewPool(ctx, cfg.DatabaseURL, cfg.DBMaxConns)
	if err != nil {
		return fmt.Errorf("connect database: %w", err)
	}
	defer pool.Close()

	if err := database.Migrate(ctx, pool); err != nil {
		return err
	}
	logger.Info("database ready", "max_conns", cfg.DBMaxConns, "version", version)

	if auth.DevLogin {
		if cfg.Production {
			return errors.New("this program was built with the test login, which is not allowed in production")
		}
		logger.Warn("TEST LOGIN IS ON: anyone who reaches this server can sign in as anyone")
	}

	// --- Features and background jobs ----------------------------------------
	box, err := secret.NewBox(cfg.EncryptionKey)
	if err != nil {
		return err
	}
	hasher, err := secret.NewHasher(cfg.IdentifierKey)
	if err != nil {
		return err
	}
	authCfg := auth.Config{
		AppleClientIDs:  cfg.Auth.AppleClientIDs,
		GoogleClientIDs: cfg.Auth.GoogleClientIDs,
		AppleWebID:      cfg.Website.AppleClientID,
		GoogleWebID:     cfg.Website.GoogleClientID,
		Endpoints:       auth.RealEndpoints,
		ClientIPHeader:  cfg.ClientIPHeader,
	}
	if cfg.Auth.AppleTeamID != "" {
		authCfg.AppleKey = &auth.AppleKey{TeamID: cfg.Auth.AppleTeamID, KeyID: cfg.Auth.AppleKeyID, PEM: cfg.Auth.ApplePrivateKey}
	} else {
		logger.Warn("no Apple key: deleting an account will not revoke its Apple access")
	}
	authSvc, err := auth.New(pool, logger, box, hasher, authCfg)
	if err != nil {
		return err
	}
	r2, err := storage.New(storage.Config{
		Endpoint:        cfg.R2.Endpoint,
		Region:          cfg.R2.Region,
		AccessKeyID:     cfg.R2.AccessKeyID,
		SecretAccessKey: cfg.R2.SecretAccessKey,
		Buckets: map[storage.Bucket]string{
			storage.Media: cfg.R2.MediaBucket, storage.Chat: cfg.R2.ChatBucket, storage.Verification: cfg.R2.VerifyBucket,
		},
		PublicBaseURL: cfg.R2.PublicBaseURL,
		UsePathStyle:  cfg.R2.UsePathStyle,
		URLTTL:        cfg.R2.UploadURLTTL,
	})
	if err != nil {
		return err
	}
	uploads := storage.NewUploads(pool, r2, logger)
	engines, err := matching.DefaultRegistry()
	if err != nil {
		return fmt.Errorf("matching engines: %w", err)
	}

	profiles := profile.New(pool, uploads, engines, logger)
	postsSvc := posts.New(pool, uploads, logger)
	plansSvc := plans.New(pool, logger, cfg.Auth.AppleClientIDs, nil)
	hub := live.NewHub(pool, logger)
	var pushKey *push.Key
	if cfg.Auth.PushKeyID != "" {
		pushKey = &push.Key{TeamID: cfg.Auth.AppleTeamID, KeyID: cfg.Auth.PushKeyID, PEM: cfg.Auth.PushPrivateKey,
			Production: push.AppleProduction, Sandbox: push.AppleSandbox}
	} else {
		logger.Warn("no push key: notifications are not sent")
	}
	pusher, err := push.New(pool, logger, pushKey, cfg.Auth.AppleClientIDs)
	if err != nil {
		return err
	}
	links := connections.New(pool, uploads, profiles, hub, pusher, logger)
	chats := chat.New(pool, uploads, profiles, hub, pusher, logger)
	verify := verification.New(pool, uploads, hasher, logger)

	handlers := authSvc.Jobs()
	handlers[push.Job] = pusher.Run
	runner := jobs.NewRunner(pool, logger, handlers)
	authSvc.OnEnqueue(runner.Wake)
	pusher.OnEnqueue(runner.Wake)
	runner.Every(24*time.Hour, "delete old jobs", runner.DeleteOld)
	runner.Every(24*time.Hour, "forget old free months", plansSvc.CleanUp)
	runner.Every(24*time.Hour, "erase old report emails", links.CleanUp)
	runner.Every(time.Hour, "erase old ID files", verify.CleanUp) // before the next line
	runner.Every(time.Hour, "clean up unused files", uploads.CleanUp)
	jobsCtx, stopJobs := context.WithCancel(context.Background())
	jobsDone := make(chan struct{})
	go func() {
		defer close(jobsDone)
		runner.Run(jobsCtx)
	}()
	go hub.Run(jobsCtx)
	defer func() { // before pool.Close
		stopJobs()
		<-jobsDone
	}()

	// --- HTTP ---------------------------------------------------------------
	router := newRouter(routerDeps{logger: logger, ping: pool.Ping, auth: authSvc, uploads: uploads, profiles: profiles, verify: verify, posts: postsSvc, connections: links, chat: chats, live: hub, push: pusher, plans: plansSvc, export: export.New(pool, uploads, logger)})

	servers := []*http.Server{newServer(net.JoinHostPort(cfg.ListenHost, cfg.Port), router)}

	if cfg.Admin.Port != "" {
		site, err := admin.New(
			admin.Deps{Pool: pool, Logger: logger, R2: r2, Auth: authSvc, Profiles: profiles, Verify: verify, Posts: postsSvc, Reports: links, Plans: plansSvc},
			admin.Config{AccessURL: cfg.Admin.AccessURL, AccessAudience: cfg.Admin.AccessAudience, Emails: cfg.Admin.Emails})
		if err != nil {
			return err
		}
		host := ""
		if cfg.Admin.AccessURL == "" { // no sign-in: never listen beyond this computer
			host = "127.0.0.1"
		}
		servers = append(servers, newServer(net.JoinHostPort(host, cfg.Admin.Port), recoverJSON(logger)(site)))
	} else {
		logger.Warn("the admin website is off: ADMIN_PORT is not set")
	}

	if cfg.Website.Port != "" {
		site, err := website.New(
			website.Deps{Logger: logger, Auth: authSvc, Reports: links, Plans: plansSvc, Box: box},
			website.Config{URL: cfg.Website.URL, ClientIPHeader: cfg.ClientIPHeader, Legal: website.Legal{
				Name: cfg.Website.LegalName, Address: cfg.Website.LegalAddress, Email: cfg.Website.ContactEmail,
				Place: cfg.Website.DataLocation, Date: cfg.Website.LegalDate,
			}})
		if err != nil {
			return err
		}
		servers = append(servers, newServer(net.JoinHostPort(cfg.ListenHost, cfg.Website.Port), recoverJSON(logger)(site)))
	} else {
		logger.Warn("the public website is off: WEBSITE_PORT is not set")
	}

	serveErr := make(chan error, len(servers))
	for _, srv := range servers {
		go func() {
			logger.Info("http server listening", "addr", srv.Addr)
			if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
				serveErr <- err
			}
		}()
	}

	select {
	case err := <-serveErr:
		return fmt.Errorf("http server: %w", err)
	case <-ctx.Done():
	}

	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
	defer cancel()
	hub.Close() // the server does not wait for WebSockets
	for _, srv := range servers {
		if err := srv.Shutdown(shutdownCtx); err != nil {
			return fmt.Errorf("http shutdown: %w", err)
		}
	}
	logger.Info("shutdown complete")
	return nil
}

func newServer(addr string, h http.Handler) *http.Server {
	return &http.Server{
		Addr:              addr,
		Handler:           h,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}
}

func newLogger(level string) *slog.Logger {
	var lvl slog.Level
	switch level {
	case "debug":
		lvl = slog.LevelDebug
	case "warn":
		lvl = slog.LevelWarn
	case "error":
		lvl = slog.LevelError
	default:
		lvl = slog.LevelInfo
	}
	return slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: lvl}))
}

func accessLog(logger *slog.Logger) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			start := time.Now()
			ww := middleware.NewWrapResponseWriter(w, r.ProtoMajor)
			next.ServeHTTP(ww, r)
			logger.Info("http request",
				"method", r.Method,
				"path", r.URL.Path,
				"status", ww.Status(),
				"bytes", ww.BytesWritten(),
				"duration_ms", float64(time.Since(start).Microseconds())/1000,
				"request_id", middleware.GetReqID(r.Context()),
			)
		})
	}
}
