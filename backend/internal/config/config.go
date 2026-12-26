// Package config loads runtime configuration from environment variables.
package config

import (
	"bytes"
	"encoding/base64"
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
	Production      bool
	Port            string
	ListenHost      string // which address to answer on; empty = all
	DatabaseURL     string
	DBMaxConns      int32
	LogLevel        string
	ShutdownTimeout time.Duration
	ClientIPHeader  string
	EncryptionKey   []byte
	IdentifierKey   []byte
	Auth            AuthConfig
	R2              R2Config
	Admin           AdminConfig
	Website         WebsiteConfig
}

// WebsiteConfig holds the public website settings.
type WebsiteConfig struct {
	Port                          string // empty = off
	URL                           string // public address, without a slash at the end
	AppleClientID, GoogleClientID string // for signing in on the website

	// For the privacy policy and the terms.
	LegalName, LegalAddress, ContactEmail, DataLocation, LegalDate string
}

// AdminConfig holds the private admin website settings.
type AdminConfig struct {
	Port           string // empty = off
	Emails         []string
	AccessURL      string // Cloudflare Access; empty = no sign-in (dev only)
	AccessAudience string
}

// AuthConfig holds the Apple and Google sign-in settings.
type AuthConfig struct {
	AppleClientIDs  []string
	GoogleClientIDs []string
	AppleTeamID     string // empty = no Apple key (dev only)
	AppleKeyID      string
	ApplePrivateKey []byte
	PushKeyID       string // empty = no notifications (dev only)
	PushPrivateKey  []byte
}

// R2Config holds Cloudflare R2 (or any S3-compatible store) settings.
type R2Config struct {
	Endpoint        string
	Region          string
	AccessKeyID     string
	SecretAccessKey string
	MediaBucket     string
	ChatBucket      string
	VerifyBucket    string
	PublicBaseURL   string
	UsePathStyle    bool
	UploadURLTTL    time.Duration
}

// Load reads and validates configuration from the environment.
// It reports every invalid or missing variable at once.
func Load() (Config, error) {
	l := &loader{}

	// Unset means production, so forgetting it can never weaken a real server.
	env := l.str("APP_ENV", "production")
	if env != "production" && env != "dev" {
		l.fail(fmt.Errorf("APP_ENV must be production or dev, got %q", env))
	}

	cfg := Config{
		Production:      env != "dev",
		Port:            l.str("PORT", "8080"),
		ListenHost:      l.str("LISTEN_HOST", ""),
		DatabaseURL:     l.required("DATABASE_URL"),
		DBMaxConns:      int32(l.integer("DB_MAX_CONNS", 8, 1, 100)),
		LogLevel:        strings.ToLower(l.str("LOG_LEVEL", "info")),
		ShutdownTimeout: l.duration("SHUTDOWN_TIMEOUT", 15*time.Second),
		ClientIPHeader:  l.str("CLIENT_IP_HEADER", ""),
		EncryptionKey:   l.key("ENCRYPTION_KEY"),
		IdentifierKey:   l.key("IDENTIFIER_HASH_KEY"),
		Auth: AuthConfig{
			AppleClientIDs:  l.list("APPLE_CLIENT_IDS"),
			GoogleClientIDs: l.list("GOOGLE_CLIENT_IDS"),
			AppleTeamID:     l.str("APPLE_TEAM_ID", ""),
			AppleKeyID:      l.str("APPLE_KEY_ID", ""),
			ApplePrivateKey: l.base64("APPLE_PRIVATE_KEY"),
			PushKeyID:       l.str("APNS_KEY_ID", ""),
			PushPrivateKey:  l.base64("APNS_PRIVATE_KEY"),
		},
		R2: R2Config{
			Endpoint:        l.str("R2_ENDPOINT", ""),
			Region:          l.str("R2_REGION", "auto"),
			AccessKeyID:     l.required("R2_ACCESS_KEY_ID"),
			SecretAccessKey: l.required("R2_SECRET_ACCESS_KEY"),
			MediaBucket:     l.required("R2_MEDIA_BUCKET"),
			ChatBucket:      l.required("R2_CHAT_BUCKET"),
			VerifyBucket:    l.required("R2_VERIFICATION_BUCKET"),
			PublicBaseURL:   strings.TrimRight(l.required("R2_PUBLIC_BASE_URL"), "/"),
			UsePathStyle:    l.boolean("R2_USE_PATH_STYLE", false),
			UploadURLTTL:    l.duration("UPLOAD_URL_TTL", 5*time.Minute),
		},
	}

	cfg.Admin = AdminConfig{
		Port:           l.str("ADMIN_PORT", ""),
		Emails:         l.list("ADMIN_EMAILS"),
		AccessURL:      strings.TrimRight(l.str("CF_ACCESS_URL", ""), "/"),
		AccessAudience: l.str("CF_ACCESS_AUDIENCE", ""),
	}
	l.checkAdmin(cfg)
	cfg.Website = WebsiteConfig{
		Port: l.str("WEBSITE_PORT", ""), URL: strings.TrimRight(l.str("WEBSITE_URL", ""), "/"),
		AppleClientID: l.str("APPLE_WEB_CLIENT_ID", ""), GoogleClientID: l.str("GOOGLE_WEB_CLIENT_ID", ""),
		LegalName: l.str("LEGAL_NAME", ""), LegalAddress: l.str("LEGAL_ADDRESS", ""), ContactEmail: l.str("CONTACT_EMAIL", ""),
		DataLocation: l.str("DATA_LOCATION", ""), LegalDate: l.str("LEGAL_DATE", ""),
	}
	l.checkWebsite(cfg)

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

	l.checkAuth(cfg)

	if err := errors.Join(l.errs...); err != nil {
		return Config{}, fmt.Errorf("invalid configuration: %w", err)
	}
	return cfg, nil
}

// devKeyPrefix marks the public example keys in .env.example.
var devKeyPrefix = []byte("dev-only-")

func (l *loader) checkAuth(cfg Config) {
	a := cfg.Auth
	set := 0
	for _, ok := range []bool{a.AppleTeamID != "", a.AppleKeyID != "", len(a.ApplePrivateKey) > 0} {
		if ok {
			set++
		}
	}
	if set != 0 && set != 3 {
		l.fail(errors.New("set all of APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY, or none"))
	}
	push := a.PushKeyID != ""
	if push != (len(a.PushPrivateKey) > 0) || (push && a.AppleTeamID == "") {
		l.fail(errors.New("set both APNS_KEY_ID and APNS_PRIVATE_KEY, with APPLE_TEAM_ID, or neither"))
	}
	if !cfg.Production {
		return
	}
	if !push {
		l.fail(errors.New("APNS_KEY_ID and APNS_PRIVATE_KEY are required in production"))
	}
	if set == 0 {
		l.fail(errors.New("APPLE_TEAM_ID, APPLE_KEY_ID and APPLE_PRIVATE_KEY are required in production"))
	}
	if len(a.AppleClientIDs) == 0 || len(a.GoogleClientIDs) == 0 {
		l.fail(errors.New("APPLE_CLIENT_IDS and GOOGLE_CLIENT_IDS are required in production"))
	}
	if cfg.ClientIPHeader == "" {
		l.fail(errors.New("CLIENT_IP_HEADER is required in production (behind Cloudflare: CF-Connecting-IP)"))
	}
	if bytes.HasPrefix(cfg.EncryptionKey, devKeyPrefix) || bytes.HasPrefix(cfg.IdentifierKey, devKeyPrefix) {
		l.fail(errors.New("ENCRYPTION_KEY and IDENTIFIER_HASH_KEY must not be the example dev keys in production"))
	}
	if bytes.Equal(cfg.EncryptionKey, cfg.IdentifierKey) {
		l.fail(errors.New("ENCRYPTION_KEY and IDENTIFIER_HASH_KEY must differ"))
	}
}

func (l *loader) checkAdmin(cfg Config) {
	a := cfg.Admin
	if a.Port == "" {
		return
	}
	if _, err := strconv.Atoi(a.Port); err != nil || a.Port == cfg.Port {
		l.fail(errors.New("ADMIN_PORT must be a number, and not the same as PORT"))
	}
	if a.AccessURL == "" && a.AccessAudience == "" && !cfg.Production {
		return
	}
	if a.AccessURL == "" || a.AccessAudience == "" || len(a.Emails) == 0 {
		l.fail(errors.New("ADMIN_PORT needs CF_ACCESS_URL, CF_ACCESS_AUDIENCE and ADMIN_EMAILS"))
	}
	if a.AccessURL != "" && !strings.HasPrefix(a.AccessURL, "https://") {
		l.fail(errors.New("CF_ACCESS_URL must look like https://your-team.cloudflareaccess.com"))
	}
}

func (l *loader) checkWebsite(cfg Config) {
	w := cfg.Website
	if w.Port == "" {
		return
	}
	if _, err := strconv.Atoi(w.Port); err != nil || w.Port == cfg.Port || w.Port == cfg.Admin.Port {
		l.fail(errors.New("WEBSITE_PORT must be a number, and not the same as PORT or ADMIN_PORT"))
	}
	l.checkURL("WEBSITE_URL", w.URL)
	if cfg.Production && (!strings.HasPrefix(w.URL, "https://") || w.AppleClientID == "" || w.GoogleClientID == "") {
		l.fail(errors.New("in production, WEBSITE_PORT needs an https WEBSITE_URL, APPLE_WEB_CLIENT_ID and GOOGLE_WEB_CLIENT_ID"))
	}
	if cfg.Production && (w.LegalName == "" || w.LegalAddress == "" || w.ContactEmail == "" || w.DataLocation == "" || w.LegalDate == "") {
		l.fail(errors.New("in production, WEBSITE_PORT needs LEGAL_NAME, LEGAL_ADDRESS, CONTACT_EMAIL, DATA_LOCATION and LEGAL_DATE for the privacy policy"))
	}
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

func (l *loader) list(key string) []string {
	var out []string
	for _, part := range strings.Split(l.str(key, ""), ",") {
		if p := strings.TrimSpace(part); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func (l *loader) base64(key string) []byte {
	v, err := base64.StdEncoding.DecodeString(l.str(key, ""))
	if err != nil {
		l.fail(fmt.Errorf("%s must be base64", key)) // never print the value
	}
	return v
}

// key reads a required 32-byte secret key.
func (l *loader) key(key string) []byte {
	v := l.base64(key)
	if len(v) != 32 {
		l.fail(fmt.Errorf("%s must be 32 bytes in base64 (make one with: openssl rand -base64 32)", key))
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

func (l *loader) checkURL(key, raw string) {
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		l.fail(fmt.Errorf("%s must be an absolute http(s) URL, got %q", key, raw))
	}
}
