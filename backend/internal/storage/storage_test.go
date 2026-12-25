package storage_test

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/database/dbtest"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
)

var ctx = context.Background()

func newAccount(t *testing.T, pool *pgxpool.Pool) (id string) {
	t.Helper()
	if err := pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text`).Scan(&id); err != nil {
		t.Fatal(err)
	}
	return id
}

func setup(t *testing.T) (*storage.Uploads, *pgxpool.Pool, string) {
	t.Helper()
	r2 := storagetest.New(t)
	pool := dbtest.New(t)
	return storage.NewUploads(pool, r2, slog.New(slog.DiscardHandler)), pool, newAccount(t, pool)
}

func create(t *testing.T, u *storage.Uploads, account string, size int64) storage.Upload {
	t.Helper()
	up, err := u.Create(ctx, account, storage.ProfilePhoto, "image/jpeg", size)
	if err != nil {
		t.Fatal(err)
	}
	return up
}

func attach(t *testing.T, u *storage.Uploads, pool *pgxpool.Pool, account, id string) (key string, err error) {
	t.Helper()
	err = pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error {
		key, err = u.Attach(ctx, tx, account, id)
		return err
	})
	return key, err
}

func get(t *testing.T, url string) int {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	return resp.StatusCode
}

func TestUploadFromLinkToPublicFile(t *testing.T) {
	u, pool, account := setup(t)
	photo := storagetest.JPEG(2000)
	up := create(t, u, account, int64(len(photo)))

	if err := u.Check(ctx, account, up.ID, storage.ProfilePhoto); !errors.Is(err, storage.ErrNotUploaded) {
		t.Errorf("before uploading: %v", err)
	}
	if status := storagetest.Put(t, up, storagetest.JPEG(3000)); status == 200 {
		t.Error("the link accepted a larger file than declared")
	}
	if status := storagetest.Put(t, up, photo); status != 200 {
		t.Fatalf("upload: %d", status)
	}
	if status := storagetest.Put(t, up, photo); status == 200 {
		t.Error("the link replaced a file that was already uploaded")
	}

	other := newAccount(t, pool)
	if err := u.Check(ctx, other, up.ID, storage.ProfilePhoto); !errors.Is(err, storage.ErrNoUpload) {
		t.Errorf("another account used the upload: %v", err)
	}
	if err := u.Check(ctx, account, up.ID, "chat_photo"); !errors.Is(err, storage.ErrNoUpload) {
		t.Errorf("the upload was used for another purpose: %v", err)
	}
	if err := u.Check(ctx, account, up.ID, storage.ProfilePhoto); err != nil {
		t.Fatal(err)
	}
	key, err := attach(t, u, pool, account, up.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := attach(t, u, pool, account, up.ID); !errors.Is(err, storage.ErrNoUpload) {
		t.Errorf("attached twice: %v", err)
	}
	if status := get(t, u.PublicURL(key)); status != 200 {
		t.Errorf("public link: %d", status)
	}
}

func TestDisguisedFileIsRejected(t *testing.T) {
	u, _, account := setup(t)
	page := []byte("<html><script>alert(1)</script></html>")
	up := create(t, u, account, int64(len(page)))
	if status := storagetest.Put(t, up, page); status != 200 {
		t.Fatalf("upload: %d", status)
	}
	if err := u.Check(ctx, account, up.ID, storage.ProfilePhoto); !errors.Is(err, storage.ErrContents) {
		t.Errorf("err = %v, want ErrContents", err)
	}
}

func TestCreateLimits(t *testing.T) {
	u, pool, account := setup(t)
	for name, tc := range map[string]struct {
		purpose storage.Purpose
		ctype   string
		size    int64
		want    error
	}{
		"purpose": {"other", "image/jpeg", 10, storage.ErrPurpose},
		"type":    {storage.ProfilePhoto, "image/svg+xml", 10, storage.ErrContentType},
		"empty":   {storage.ProfilePhoto, "image/jpeg", 0, storage.ErrSize},
		"large":   {storage.ProfilePhoto, "image/jpeg", 2<<20 + 1, storage.ErrSize},
	} {
		if _, err := u.Create(ctx, account, tc.purpose, tc.ctype, tc.size); !errors.Is(err, tc.want) {
			t.Errorf("%s: %v, want %v", name, err, tc.want)
		}
	}
	if _, err := pool.Exec(ctx, `INSERT INTO uploads (account_id, bucket, object_key, content_type, size_bytes)
		SELECT $1, 'media', 'k' || n, 'image/jpeg', 1 FROM generate_series(1, 60) n`, account); err != nil {
		t.Fatal(err)
	}
	if _, err := u.Create(ctx, account, storage.ProfilePhoto, "image/jpeg", 10); !errors.Is(err, storage.ErrTooMany) {
		t.Errorf("no hourly limit: %v", err)
	}
}

func TestCleanUpDeletesOnlyUnusedFiles(t *testing.T) {
	u, pool, account := setup(t)
	leaver := newAccount(t, pool)
	photo := storagetest.JPEG(100)
	urls, ids := map[string]string{}, map[string]string{}
	for name, owner := range map[string]string{"used": account, "fresh": account, "forgotten": account, "detached": account, "leaver": leaver} {
		up := create(t, u, owner, 100)
		if status := storagetest.Put(t, up, photo); status != 200 {
			t.Fatalf("upload: %d", status)
		}
		var key string
		if err := pool.QueryRow(ctx, `SELECT object_key FROM uploads WHERE id = $1`, up.ID).Scan(&key); err != nil {
			t.Fatal(err)
		}
		urls[name], ids[name] = u.PublicURL(key), up.ID
	}
	for name, owner := range map[string]string{"used": account, "detached": account, "leaver": leaver} {
		key, err := attach(t, u, pool, owner, ids[name])
		if err != nil {
			t.Fatal(err)
		}
		if name == "detached" {
			if err := pgx.BeginFunc(ctx, pool, func(tx pgx.Tx) error { return u.Detach(ctx, tx, storage.Media, key) }); err != nil {
				t.Fatal(err)
			}
			if _, err := attach(t, u, pool, account, ids[name]); !errors.Is(err, storage.ErrNoUpload) {
				t.Errorf("a removed file was attached again: %v", err)
			}
		}
	}
	for _, sql := range []string{
		`UPDATE uploads SET created_at = NOW() - INTERVAL '2 days' WHERE id IN ('` + ids["used"] + `', '` + ids["forgotten"] + `', '` + ids["leaver"] + `')`,
		`DELETE FROM accounts WHERE id = '` + leaver + `'`,
	} {
		if _, err := pool.Exec(ctx, sql); err != nil {
			t.Fatal(err)
		}
	}
	if err := u.CleanUp(ctx); err != nil {
		t.Fatal(err)
	}
	for name, want := range map[string]int{"used": 200, "fresh": 200, "forgotten": 404, "detached": 404, "leaver": 404} {
		if got := get(t, urls[name]); got != want {
			t.Errorf("%s file: %d, want %d", name, got, want)
		}
	}
	var left int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM uploads`).Scan(&left); err != nil || left != 2 {
		t.Errorf("%d upload rows left, want 2 (%v)", left, err)
	}
}

// The chat and ID buckets must never be readable without a signed link.
func TestPrivateBucketsArePrivate(t *testing.T) {
	endpoint := os.Getenv("R2_TEST_ENDPOINT")
	if endpoint == "" {
		t.Skip("R2_TEST_ENDPOINT not set (use make test)")
	}
	for bucket, want := range map[string]int{
		"lensdm-chat-test": 403, "lensdm-verification-test": 403, "lensdm-chat": 403, "lensdm-verification": 403,
		"lensdm-media-test": 404, // public: says plainly that the file is missing
	} {
		if got := get(t, endpoint+"/"+bucket+"/missing.jpg"); got != want {
			t.Errorf("%s: %d, want %d", bucket, got, want)
		}
	}
}

func TestLinkForRealR2(t *testing.T) {
	cfg := storage.Config{
		Endpoint: "https://acct123.r2.cloudflarestorage.com", AccessKeyID: "AKID", SecretAccessKey: "s",
		Buckets:       map[storage.Bucket]string{storage.Media: "media1", storage.Chat: "chat1", storage.Verification: "ids1"},
		PublicBaseURL: "https://cdn.example.com/", URLTTL: 5 * time.Minute,
	}
	r2, err := storage.New(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if got := r2.PublicURL("a/b.jpg"); got != "https://cdn.example.com/a/b.jpg" {
		t.Errorf("public URL = %s", got)
	}
	pool := dbtest.New(t)
	up := create(t, storage.NewUploads(pool, r2, slog.New(slog.DiscardHandler)), newAccount(t, pool), 10)
	link, err := url.Parse(up.URL)
	if err != nil {
		t.Fatal(err)
	}
	if link.Host != "media1.acct123.r2.cloudflarestorage.com" {
		t.Errorf("host = %s", link.Host)
	}
	q := link.Query()
	if q.Get("X-Amz-SignedHeaders") != "content-length;content-type;host;if-none-match" || q.Get("X-Amz-Expires") != "300" {
		t.Errorf("signed headers = %s, expires = %s", q.Get("X-Amz-SignedHeaders"), q.Get("X-Amz-Expires"))
	}
	if strings.Contains(strings.ToLower(up.URL), "checksum") {
		t.Error("the link carries a checksum, which some stores reject")
	}

	cfg.Buckets[storage.Verification] = "media1"
	if _, err := storage.New(cfg); err == nil {
		t.Error("ID documents may share the public bucket")
	}
}
