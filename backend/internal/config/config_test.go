package config

import (
	"bytes"
	"encoding/base64"
	"strings"
	"testing"
)

func setAll(t *testing.T, env map[string]string) {
	t.Helper()
	key := func(b byte) string { return base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{b}, 32)) }
	base := map[string]string{
		"APP_ENV": "", "DATABASE_URL": "postgres://x", "R2_ENDPOINT": "http://x", "R2_ACCESS_KEY_ID": "x",
		"R2_SECRET_ACCESS_KEY": "x", "R2_MEDIA_BUCKET": "m", "R2_CHAT_BUCKET": "c", "R2_VERIFICATION_BUCKET": "v", "R2_PUBLIC_BASE_URL": "http://x",
		"ENCRYPTION_KEY": key(1), "IDENTIFIER_HASH_KEY": key(2), "CLIENT_IP_HEADER": "CF-Connecting-IP",
		"APPLE_CLIENT_IDS": "a, b", "GOOGLE_CLIENT_IDS": "g", "APPLE_TEAM_ID": "T", "APPLE_KEY_ID": "K",
		"APPLE_PRIVATE_KEY": base64.StdEncoding.EncodeToString([]byte("pem")),
	}
	for k, v := range env {
		base[k] = v
	}
	for k, v := range base {
		t.Setenv(k, v)
	}
}

func TestProductionIsStrict(t *testing.T) {
	setAll(t, nil)
	cfg, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if !cfg.Production || len(cfg.Auth.AppleClientIDs) != 2 {
		t.Errorf("cfg = %+v", cfg)
	}
	devKey := base64.StdEncoding.EncodeToString([]byte("dev-only-encryption-key-32-bytes"))
	for name, tc := range map[string]struct {
		env  map[string]string
		want string
	}{
		"example key":  {map[string]string{"ENCRYPTION_KEY": devKey}, "example dev keys"},
		"no apple key": {map[string]string{"APPLE_TEAM_ID": "", "APPLE_KEY_ID": "", "APPLE_PRIVATE_KEY": ""}, "required in production"},
		"partial key":  {map[string]string{"APPLE_KEY_ID": ""}, "or none"},
		"no google":    {map[string]string{"GOOGLE_CLIENT_IDS": ""}, "GOOGLE_CLIENT_IDS"},
		"no ip header": {map[string]string{"CLIENT_IP_HEADER": ""}, "CLIENT_IP_HEADER"},
		"short key":    {map[string]string{"IDENTIFIER_HASH_KEY": "c2hvcnQ="}, "32 bytes"},
		"unknown env":  {map[string]string{"APP_ENV": "prod"}, "APP_ENV"},
	} {
		t.Run(name, func(t *testing.T) {
			setAll(t, tc.env)
			if _, err := Load(); err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Errorf("err = %v, want mention of %q", err, tc.want)
			}
		})
	}
}

func TestDevNeedsNoProviderSetup(t *testing.T) {
	setAll(t, map[string]string{"APP_ENV": "dev", "CLIENT_IP_HEADER": "", "GOOGLE_CLIENT_IDS": "",
		"APPLE_TEAM_ID": "", "APPLE_KEY_ID": "", "APPLE_PRIVATE_KEY": ""})
	if _, err := Load(); err != nil {
		t.Fatal(err)
	}
}
