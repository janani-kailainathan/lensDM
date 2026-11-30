package storage

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
)

var fixedID = uuid.MustParse("0192f0c4-7d1e-7a3b-9c2d-1e2f3a4b5c6d")

func newTestR2(t *testing.T, pathStyle bool, endpoint string) *R2 {
	t.Helper()
	r, err := New(Config{
		Endpoint:        endpoint,
		Region:          "auto",
		AccessKeyID:     "AKIDTEST",
		SecretAccessKey: "secret",
		Bucket:          "lensdm-media",
		PublicBaseURL:   "https://cdn.example.com/",
		UsePathStyle:    pathStyle,
		URLTTL:          5 * time.Minute,
	})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	r.now = func() time.Time { return time.Date(2026, 11, 25, 10, 30, 0, 0, time.UTC) }
	r.newID = func() (uuid.UUID, error) { return fixedID, nil }
	return r
}

func TestPresignUpload_PathStyle(t *testing.T) {
	r := newTestR2(t, true, "http://localhost:9000")

	out, err := r.PresignUpload(context.Background(), "image/webp", PurposePost)
	if err != nil {
		t.Fatalf("PresignUpload: %v", err)
	}

	wantKey := "post/2026/11/25/" + fixedID.String() + ".webp"
	if out.ObjectKey != wantKey {
		t.Errorf("ObjectKey = %q, want %q", out.ObjectKey, wantKey)
	}
	if out.PublicURL != "https://cdn.example.com/"+wantKey {
		t.Errorf("PublicURL = %q", out.PublicURL)
	}
	if out.Method != http.MethodPut {
		t.Errorf("Method = %q, want PUT", out.Method)
	}
	if out.Headers["Content-Type"] != "image/webp" {
		t.Errorf("Headers = %v", out.Headers)
	}
	if want := time.Date(2026, 11, 25, 10, 35, 0, 0, time.UTC); !out.ExpiresAt.Equal(want) {
		t.Errorf("ExpiresAt = %v, want %v", out.ExpiresAt, want)
	}

	u, err := url.Parse(out.UploadURL)
	if err != nil {
		t.Fatalf("parse upload URL: %v", err)
	}
	if u.Host != "localhost:9000" || u.Path != "/lensdm-media/"+wantKey {
		t.Errorf("upload URL host/path = %s%s", u.Host, u.Path)
	}
	q := u.Query()
	checks := map[string]string{
		"X-Amz-Algorithm": "AWS4-HMAC-SHA256",
		"X-Amz-Expires":   "300",
	}
	for k, want := range checks {
		if got := q.Get(k); got != want {
			t.Errorf("%s = %q, want %q", k, got, want)
		}
	}
	if !strings.HasPrefix(q.Get("X-Amz-Credential"), "AKIDTEST/") {
		t.Errorf("X-Amz-Credential = %q", q.Get("X-Amz-Credential"))
	}
	signed := strings.Split(q.Get("X-Amz-SignedHeaders"), ";")
	if !contains(signed, "content-type") || !contains(signed, "host") {
		t.Errorf("X-Amz-SignedHeaders = %v; content-type must be signed", signed)
	}
	if q.Get("X-Amz-Signature") == "" {
		t.Error("missing X-Amz-Signature")
	}
	for k := range q {
		if strings.HasPrefix(strings.ToLower(k), "x-amz-checksum") || strings.HasPrefix(strings.ToLower(k), "x-amz-sdk-checksum") {
			t.Errorf("presigned URL unexpectedly carries checksum parameter %s", k)
		}
	}
}

func TestPresignUpload_VirtualHostedR2(t *testing.T) {
	r := newTestR2(t, false, "https://acct123.r2.cloudflarestorage.com")
	out, err := r.PresignUpload(context.Background(), "audio/aac", PurposeChat)
	if err != nil {
		t.Fatalf("PresignUpload: %v", err)
	}
	u, err := url.Parse(out.UploadURL)
	if err != nil {
		t.Fatal(err)
	}
	if u.Scheme != "https" || u.Host != "lensdm-media.acct123.r2.cloudflarestorage.com" {
		t.Errorf("host = %s://%s", u.Scheme, u.Host)
	}
	if want := "/chat/2026/11/25/" + fixedID.String() + ".aac"; u.Path != want {
		t.Errorf("path = %q, want %q", u.Path, want)
	}
	if !ValidKey(out.ObjectKey, PurposeChat) {
		t.Errorf("generated key %q fails ValidKey", out.ObjectKey)
	}
}

func TestPresignUpload_RejectsBadInput(t *testing.T) {
	r := newTestR2(t, true, "http://localhost:9000")
	cases := []struct {
		fileType string
		purpose  Purpose
		want     error
	}{
		{"video/mp4", PurposePost, ErrInvalidFileType},
		{"image/png", PurposePost, ErrInvalidFileType},
		{"", PurposeChat, ErrInvalidFileType},
		{"image/webp", "avatar", ErrInvalidPurpose},
		{"audio/aac", "", ErrInvalidPurpose},
	}
	for _, tc := range cases {
		if _, err := r.PresignUpload(context.Background(), tc.fileType, tc.purpose); err != tc.want {
			t.Errorf("PresignUpload(%q, %q) err = %v, want %v", tc.fileType, tc.purpose, err, tc.want)
		}
	}
}

func TestValidKey(t *testing.T) {
	id := fixedID.String()
	cases := []struct {
		key     string
		purpose Purpose
		want    bool
	}{
		{"post/2026/11/25/" + id + ".webp", PurposePost, true},
		{"chat/2026/11/25/" + id + ".aac", PurposeChat, true},
		{"chat/2026/11/25/" + id + ".webp", PurposePost, false}, // wrong purpose
		{"post/2026/11/25/" + id + ".exe", PurposePost, false},
		{"post/../../secrets/" + id + ".webp", PurposePost, false},
		{"https://evil.example.com/x.webp", PurposePost, false},
		{"", PurposePost, false},
	}
	for _, tc := range cases {
		if got := ValidKey(tc.key, tc.purpose); got != tc.want {
			t.Errorf("ValidKey(%q, %q) = %v, want %v", tc.key, tc.purpose, got, tc.want)
		}
	}
}

func TestHandleUploadURL(t *testing.T) {
	r := newTestR2(t, true, "http://localhost:9000")

	t.Run("ok", func(t *testing.T) {
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodPost, "/api/v1/upload-url",
			strings.NewReader(`{"file_type":"image/webp","purpose":"chat"}`))
		req.Header.Set("Content-Type", "application/json")
		r.HandleUploadURL(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, body = %s", rec.Code, rec.Body)
		}
		var out UploadURL
		if err := json.NewDecoder(rec.Body).Decode(&out); err != nil {
			t.Fatal(err)
		}
		if !strings.HasPrefix(out.ObjectKey, "chat/") || out.UploadURL == "" {
			t.Errorf("unexpected response %+v", out)
		}
	})

	for name, body := range map[string]string{
		"bad type":      `{"file_type":"video/mp4","purpose":"post"}`,
		"bad purpose":   `{"file_type":"image/webp","purpose":"x"}`,
		"unknown field": `{"file_type":"image/webp","purpose":"post","size":1}`,
		"not json":      `nope`,
	} {
		t.Run(name, func(t *testing.T) {
			rec := httptest.NewRecorder()
			req := httptest.NewRequest(http.MethodPost, "/api/v1/upload-url", strings.NewReader(body))
			r.HandleUploadURL(rec, req)
			if rec.Code != http.StatusBadRequest {
				t.Errorf("status = %d, want 400 (body %s)", rec.Code, rec.Body)
			}
		})
	}
}

// TestR2Integration uploads through a real presigned URL. It runs only when
// R2_TEST_ENDPOINT is set (e.g. the local S3 mock from docker-compose).
func TestR2Integration(t *testing.T) {
	endpoint := os.Getenv("R2_TEST_ENDPOINT")
	if endpoint == "" {
		t.Skip("R2_TEST_ENDPOINT not set")
	}
	r, err := New(Config{
		Endpoint:        endpoint,
		Region:          envOr("R2_TEST_REGION", "us-east-1"),
		AccessKeyID:     envOr("R2_TEST_ACCESS_KEY_ID", "lensdmdev"),
		SecretAccessKey: envOr("R2_TEST_SECRET_ACCESS_KEY", "lensdmdevsecret"),
		Bucket:          envOr("R2_TEST_BUCKET", "lensdm-media"),
		PublicBaseURL:   endpoint,
		UsePathStyle:    true,
		URLTTL:          5 * time.Minute,
	})
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()

	out, err := r.PresignUpload(ctx, "image/webp", PurposePost)
	if err != nil {
		t.Fatal(err)
	}
	exists, err := r.ObjectExists(ctx, out.ObjectKey)
	if err != nil || exists {
		t.Fatalf("before upload: exists=%v err=%v", exists, err)
	}

	req, err := http.NewRequest(out.Method, out.UploadURL, bytes.NewReader([]byte("RIFF....WEBPVP8 ")))
	if err != nil {
		t.Fatal(err)
	}
	for k, v := range out.Headers {
		req.Header.Set(k, v)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("presigned PUT status = %d", resp.StatusCode)
	}

	exists, err = r.ObjectExists(ctx, out.ObjectKey)
	if err != nil || !exists {
		t.Fatalf("after upload: exists=%v err=%v", exists, err)
	}
}

func contains(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

func envOr(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}
