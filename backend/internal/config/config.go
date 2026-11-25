// Package config loads runtime configuration from environment variables.
package config

import (
	"errors"
	"fmt"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

// Config is the fully validated runtime configuration.
type Config struct {
	Port            string
	DatabaseURL     string
	DBMaxConns      int32
	LogLevel        string
	AllowedOrigins  []string
	ShutdownTimeout time.Duration
	FeedCacheTTL    time.Duration
	R2              R2Config
	Chat            ChatConfig
}

// R2Config holds Cloudflare R2 (or any S3-compatible store) settings.
type R2Config struct {
	Endpoint        string
	Region          string
	AccessKeyID     string
	SecretAccessKey string
	Bucket          string
	PublicBaseURL   string
	UsePathStyle    bool
	UploadURLTTL    time.Duration
}

// ChatConfig tunes the asynchronous chat persistence pipeline.
type ChatConfig struct {
	BatchSize     int
	FlushInterval time.Duration
	Workers       int
	QueueSize     int
}

// Load reads and validates configuration from the environment.
// It reports every invalid or missing variable at once.
func Load() (Config, error) {
	l := &loader{}

	cfg := Config{
		Port:            l.str("PORT", "8080"),
		DatabaseURL:     l.required("DATABASE_URL"),
		DBMaxConns:      int32(l.integer("DB_MAX_CONNS", 8, 1, 100)),
		LogLevel:        strings.ToLower(l.str("LOG_LEVEL", "info")),
		AllowedOrigins:  l.list("ALLOWED_ORIGINS"),
		ShutdownTimeout: l.duration("SHUTDOWN_TIMEOUT", 15*time.Second),
		FeedCacheTTL:    l.duration("FEED_CACHE_TTL", 30*time.Second),
		R2: R2Config{
			Endpoint:        l.str("R2_ENDPOINT", ""),
			Region:          l.str("R2_REGION", "auto"),
			AccessKeyID:     l.required("R2_ACCESS_KEY_ID"),
			SecretAccessKey: l.required("R2_SECRET_ACCESS_KEY"),
			Bucket:          l.required("R2_BUCKET"),
			PublicBaseURL:   strings.TrimRight(l.required("R2_PUBLIC_BASE_URL"), "/"),
			UsePathStyle:    l.boolean("R2_USE_PATH_STYLE", false),
			UploadURLTTL:    l.duration("UPLOAD_URL_TTL", 5*time.Minute),
		},
		Chat: ChatConfig{
			BatchSize:     l.integer("CHAT_BATCH_SIZE", 50, 1, 1000),
			FlushInterval: l.duration("CHAT_FLUSH_INTERVAL", 2*time.Second),
			Workers:       l.integer("CHAT_WORKERS", 2, 1, 32),
			QueueSize:     l.integer("CHAT_QUEUE_SIZE", 8192, 1, 1_000_000),
		},
	}

	if cfg.R2.Endpoint == "" {
		if account := l.str("R2_ACCOUNT_ID", ""); account != "" {
			cfg.R2.Endpoint = fmt.Sprintf("https://%s.r2.cloudflarestorage.com", account)
		} else {
			l.fail(errors.New("either R2_ENDPOINT or R2_ACCOUNT_ID is required"))
		}
	}
	if cfg.R2.Endpoint != "" {
		l.checkURL("R2_ENDPOINT", cfg.R2.Endpoint)
	}
	if cfg.R2.PublicBaseURL != "" {
		l.checkURL("R2_PUBLIC_BASE_URL", cfg.R2.PublicBaseURL)
	}
	if _, err := strconv.Atoi(cfg.Port); err != nil {
		l.fail(fmt.Errorf("PORT must be numeric, got %q", cfg.Port))
	}
	switch cfg.LogLevel {
	case "debug", "info", "warn", "error":
	default:
		l.fail(fmt.Errorf("LOG_LEVEL must be one of debug|info|warn|error, got %q", cfg.LogLevel))
	}

	if err := errors.Join(l.errs...); err != nil {
		return Config{}, fmt.Errorf("invalid configuration: %w", err)
	}
	return cfg, nil
}

type loader struct {
	errs []error
}

func (l *loader) fail(err error) { l.errs = append(l.errs, err) }

func (l *loader) str(key, def string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return def
}

func (l *loader) required(key string) string {
	v := l.str(key, "")
	if v == "" {
		l.fail(fmt.Errorf("%s is required", key))
	}
	return v
}

func (l *loader) integer(key string, def, min, max int) int {
	raw := l.str(key, "")
	if raw == "" {
		return def
	}
	v, err := strconv.Atoi(raw)
	if err != nil || v < min || v > max {
		l.fail(fmt.Errorf("%s must be an integer in [%d, %d], got %q", key, min, max, raw))
		return def
	}
	return v
}

func (l *loader) duration(key string, def time.Duration) time.Duration {
	raw := l.str(key, "")
	if raw == "" {
		return def
	}
	v, err := time.ParseDuration(raw)
	if err != nil || v <= 0 {
		l.fail(fmt.Errorf("%s must be a positive duration (e.g. 30s), got %q", key, raw))
		return def
	}
	return v
}

func (l *loader) boolean(key string, def bool) bool {
	raw := l.str(key, "")
	if raw == "" {
		return def
	}
	v, err := strconv.ParseBool(raw)
	if err != nil {
		l.fail(fmt.Errorf("%s must be a boolean, got %q", key, raw))
		return def
	}
	return v
}

func (l *loader) list(key string) []string {
	raw := l.str(key, "")
	if raw == "" {
		return nil
	}
	var out []string
	for _, part := range strings.Split(raw, ",") {
		if p := strings.TrimSpace(part); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func (l *loader) checkURL(key, raw string) {
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		l.fail(fmt.Errorf("%s must be an absolute http(s) URL, got %q", key, raw))
	}
}
