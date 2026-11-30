package feed

import (
	"context"
	"errors"
	"math"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"

	"lensdm/internal/database"
)

func TestFormatVector(t *testing.T) {
	if got, err := FormatVector([]float32{0.5, -1, 2.25}); err != nil || got != "[0.5,-1,2.25]" {
		t.Errorf("FormatVector = %q, %v", got, err)
	}
	for _, bad := range [][]float32{nil, {1, 2}, {0, 0, 0}, {1, 2, float32(math.Inf(1))}} {
		if _, err := FormatVector(bad); !errors.Is(err, ErrInvalidArgument) {
			t.Errorf("FormatVector(%v) err = %v, want ErrInvalidArgument", bad, err)
		}
	}
}

func TestWindowCopies(t *testing.T) {
	src := []Post{{ID: "a"}, {ID: "b"}, {ID: "c"}}
	got := window(src, 2, 1)
	if len(got) != 2 || got[0].ID != "b" || got[1].ID != "c" {
		t.Fatalf("window = %+v", got)
	}
	got[0].ID = "mutated"
	if src[1].ID != "b" {
		t.Error("window must not alias the cached slice")
	}
	if len(window(src, 5, 10)) != 0 {
		t.Error("offset past end should yield empty page")
	}
}

// TestFeedIntegration checks pgvector ordering and the trending fallback.
// Set TEST_DATABASE_URL to run it.
func TestFeedIntegration(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := database.NewPool(ctx, dsn, 4)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close) // runs after the per-row cleanups registered below
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	svc := NewService(pool, 30*time.Second, func(k string) string { return "https://cdn/" + k })

	newUser := func() User {
		u, err := svc.CreateUser(ctx, "f_"+uuid.NewString()[:8], "Tester")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1::text::uuid`, u.ID) })
		return u
	}
	creator, viewer, newcomer := newUser(), newUser(), newUser()

	if _, err := svc.CreateUser(ctx, creator.Username, ""); !errors.Is(err, ErrUsernameTaken) {
		t.Errorf("duplicate username err = %v", err)
	}

	key := func(ext string) *string { k := "post/2026/11/25/" + uuid.NewString() + ext; return &k }
	near, err := svc.CreatePost(ctx, NewPost{UserID: creator.ID, Caption: "near", ImageR2Key: key(".webp"), Embedding: []float32{1, 0.1, 0}})
	if err != nil {
		t.Fatal(err)
	}
	if near.ImageURL != "https://cdn/"+*near.ImageR2Key {
		t.Errorf("ImageURL = %q", near.ImageURL)
	}
	far, err := svc.CreatePost(ctx, NewPost{UserID: creator.ID, Caption: "far", AudioR2Key: key(".aac"), Embedding: []float32{-1, 0, 0}})
	if err != nil {
		t.Fatal(err)
	}

	if err := svc.SetPreferences(ctx, viewer.ID, []float32{1, 0, 0}); err != nil {
		t.Fatal(err)
	}
	if err := svc.SetPreferences(ctx, uuid.NewString(), []float32{1, 0, 0}); !errors.Is(err, ErrUserNotFound) {
		t.Errorf("SetPreferences(unknown) err = %v", err)
	}

	page, err := svc.Feed(ctx, viewer.ID, MaxPageSize, 0)
	if err != nil {
		t.Fatal(err)
	}
	if page.Source != "personalized" {
		t.Fatalf("source = %q", page.Source)
	}
	idx := map[string]int{}
	for i, p := range page.Posts {
		idx[p.ID] = i
	}
	ni, nok := idx[near.ID]
	fi, fok := idx[far.ID]
	if !nok || !fok || ni > fi {
		t.Errorf("near post (pos %d, found %v) should rank above far post (pos %d, found %v)", ni, nok, fi, fok)
	}
	if page.Posts[ni].Distance == nil || *page.Posts[ni].Distance > 0.01 {
		t.Errorf("near distance = %v", page.Posts[ni].Distance)
	}

	fallback, err := svc.Feed(ctx, newcomer.ID, 10, 0)
	if err != nil {
		t.Fatal(err)
	}
	if fallback.Source != "trending" || len(fallback.Posts) == 0 {
		t.Errorf("fallback = %s with %d posts", fallback.Source, len(fallback.Posts))
	}

	if _, err := svc.Feed(ctx, viewer.ID, 50, 90); !errors.Is(err, ErrInvalidArgument) {
		t.Errorf("window overflow err = %v", err)
	}
	if _, err := svc.CreatePost(ctx, NewPost{UserID: uuid.NewString(), ImageR2Key: key(".webp")}); !errors.Is(err, ErrUserNotFound) {
		t.Errorf("CreatePost(unknown user) err = %v", err)
	}
}
