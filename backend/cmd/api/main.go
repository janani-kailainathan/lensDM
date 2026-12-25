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

	"lensdm/internal/auth"
	"lensdm/internal/config"
	"lensdm/internal/database"
	"lensdm/internal/jobs"
	"lensdm/internal/secret"
)

const requestTimeout = 10 * time.Second

func main() {
	if err := run(); err != nil {
		slog.Error("server exited with error", "error", err)
		os.Exit(1)
	}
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
	logger.Info("database ready", "max_conns", cfg.DBMaxConns)

	// --- Sign-in and background jobs -----------------------------------------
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
	runner := jobs.NewRunner(pool, logger, authSvc.Jobs())
	authSvc.OnEnqueue(runner.Wake)
	jobsCtx, stopJobs := context.WithCancel(context.Background())
	jobsDone := make(chan struct{})
	go func() {
		defer close(jobsDone)
		runner.Run(jobsCtx)
	}()
	defer func() { // before pool.Close
		stopJobs()
		<-jobsDone
	}()

	// --- HTTP ---------------------------------------------------------------
	router := newRouter(routerDeps{logger: logger, ping: pool.Ping, auth: authSvc})

	srv := &http.Server{
		Addr:              net.JoinHostPort("", cfg.Port),
		Handler:           router,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 << 10,
	}

	serveErr := make(chan error, 1)
	go func() {
		logger.Info("http server listening", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			serveErr <- err
		}
		close(serveErr)
	}()

	select {
	case err := <-serveErr:
		if err != nil {
			return fmt.Errorf("http server: %w", err)
		}
	case <-ctx.Done():
	}

	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		return fmt.Errorf("http shutdown: %w", err)
	}
	logger.Info("shutdown complete")
	return nil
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
