// Package storagetest connects tests to the test buckets in MinIO.
package storagetest

import (
	"bytes"
	"net/http"
	"os"
	"testing"
	"time"

	"lensdm/internal/storage"
)

// New returns storage on the test buckets. It skips the test when
// R2_TEST_ENDPOINT is unset; `make test` always sets it.
func New(t *testing.T) *storage.R2 {
	t.Helper()
	endpoint := os.Getenv("R2_TEST_ENDPOINT")
	if endpoint == "" {
		t.Skip("R2_TEST_ENDPOINT not set (use make test)")
	}
	r2, err := storage.New(storage.Config{
		Endpoint: endpoint, Region: "us-east-1", AccessKeyID: "lensdmdev", SecretAccessKey: "lensdmdevsecret",
		Buckets: map[storage.Bucket]string{
			storage.Media: "lensdm-media-test", storage.Chat: "lensdm-chat-test", storage.Verification: "lensdm-verification-test",
		},
		PublicBaseURL: endpoint + "/lensdm-media-test", UsePathStyle: true, URLTTL: 5 * time.Minute,
	})
	if err != nil {
		t.Fatal(err)
	}
	return r2
}

// JPEG returns n bytes that look like a JPEG file.
func JPEG(n int) []byte {
	return append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, make([]byte, n-4)...)
}

// Put sends body the way an app would and returns the HTTP status.
func Put(t *testing.T, up storage.Upload, body []byte) int {
	t.Helper()
	req, err := http.NewRequest(up.Method, up.URL, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	for k, v := range up.Headers {
		req.Header.Set(k, v)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	return resp.StatusCode
}
