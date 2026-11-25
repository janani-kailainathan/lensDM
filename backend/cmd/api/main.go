// Command api runs the mydm backend: feed, presigned uploads and
// real-time chat, all in one small process.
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

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/jackc/pgx/v5/pgxpool"

	"mydm/internal/chat"
	"mydm/internal/config"
	"mydm/internal/database"
	"mydm/internal/feed"
	"mydm/internal/httpx"
	"mydm/internal/storage"
)

const (
	retentionInterval = 24 * time.Hour
	retentionSQL      = `DELETE FROM chat_messages WHERE created_at < NOW() - INTERVAL '30 days';`
	requestTimeout    = 10 * time.Second
)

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

	r2, err := storage.New(storage.Config{
		Endpoint:        cfg.R2.Endpoint,
		Region:          cfg.R2.Region,
		AccessKeyID:     cfg.R2.AccessKeyID,
		SecretAccessKey: cfg.R2.SecretAccessKey,
		Bucket:          cfg.R2.Bucket,
		PublicBaseURL:   cfg.R2.PublicBaseURL,
		UsePathStyle:    cfg.R2.UsePathStyle,
		URLTTL:          cfg.R2.UploadURLTTL,
	})
	if err != nil {
		return err
	}

	// --- Domain services ----------------------------------------------------
	feedSvc := feed.NewService(pool, cfg.FeedCacheTTL, r2.PublicURL)
	feedHandler := feed.NewHandler(feedSvc, r2, logger)

	chatStore := chat.NewPGStore(pool)
	chatWorker := chat.NewWorker(chatStore, chat.WorkerConfig{
		BatchSize:     cfg.Chat.BatchSize,
		FlushInterval: cfg.Chat.FlushInterval,
		Workers:       cfg.Chat.Workers,
		QueueSize:     cfg.Chat.QueueSize,
	}, logger)
	chatWorker.Start()
	hub := chat.NewHub(chatWorker, r2.PublicURL, logger)
	chatHandler := chat.NewHandler(hub, chatStore, chatStore, cfg.AllowedOrigins, logger)

	retentionDone := make(chan struct{})
	go func() {
		defer close(retentionDone)
		runRetention(ctx, pool, logger)
	}()

	// --- HTTP ---------------------------------------------------------------
	router := chi.NewRouter()
	router.Use(middleware.RequestID, middleware.Recoverer)

	router.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		pingCtx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		status, code := "ok", http.StatusOK
		if err := pool.Ping(pingCtx); err != nil {
			status, code = "database unavailable", http.StatusServiceUnavailable
		}
		httpx.WriteJSON(w, code, map[string]any{
			"status":       status,
			"chat_online":  hub.Online(),
			"chat_storage": chatWorker.Stats(),
		})
	})

	router.Route("/api/v1", func(api chi.Router) {
		// Plain request/response endpoints get a deadline and access logs.
		api.Group(func(g chi.Router) {
			g.Use(accessLog(logger), middleware.Timeout(requestTimeout))
			feedHandler.Routes(g)
			g.Post("/upload-url", r2.HandleUploadURL)
			g.Get("/chat/history", chatHandler.History)
		})
		// Long-lived WebSocket: no request timeout.
		api.Get("/chat/ws", chatHandler.ServeWS)
	})

	srv := &http.Server{
		Addr:              net.JoinHostPort("", cfg.Port),
		Handler:           router,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      15 * time.Second, // WebSocket pumps set their own deadlines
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
			stop()
			<-retentionDone
			return errors.Join(fmt.Errorf("http server: %w", err), shutdownChat(hub, chatWorker, cfg.ShutdownTimeout))
		}
	case <-ctx.Done():
	}

	// --- Graceful shutdown ----------------------------------------------------
	// Order matters: stop new HTTP traffic, close sockets (so no new messages
	// arrive), then drain the persistence queue, then close the DB pool.
	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
	defer cancel()

	var errs []error
	if err := srv.Shutdown(shutdownCtx); err != nil {
		errs = append(errs, fmt.Errorf("http shutdown: %w", err))
	}
	if err := shutdownChat(hub, chatWorker, cfg.ShutdownTimeout); err != nil {
		errs = append(errs, err)
	}
	<-retentionDone
	logger.Info("shutdown complete", "chat_storage", chatWorker.Stats())
	return errors.Join(errs...)
}

func shutdownChat(hub *chat.Hub, worker *chat.Worker, timeout time.Duration) error {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	var errs []error
	if err := hub.Shutdown(ctx); err != nil {
		errs = append(errs, err)
	}
	if err := worker.Close(ctx); err != nil {
		errs = append(errs, err)
	}
	return errors.Join(errs...)
}

// runRetention deletes chat messages older than 30 days once at start-up and
// then every 24 hours until ctx is cancelled.
func runRetention(ctx context.Context, pool *pgxpool.Pool, logger *slog.Logger) {
	purge := func() {
		qctx, cancel := context.WithTimeout(ctx, 5*time.Minute)
		defer cancel()
		start := time.Now()
		tag, err := pool.Exec(qctx, retentionSQL)
		if err != nil {
			if ctx.Err() == nil {
				logger.Error("chat retention purge failed", "error", err)
			}
			return
		}
		logger.Info("chat retention purge complete",
			"deleted", tag.RowsAffected(), "took", time.Since(start).Round(time.Millisecond).String())
	}

	purge()
	ticker := time.NewTicker(retentionInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			purge()
		}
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
