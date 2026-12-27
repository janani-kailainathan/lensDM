package posts_test

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/matching"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
)

var ctx = context.Background()

type env struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	posts   *posts.Service
	api     http.Handler
}

func newEnv(t *testing.T) *env {
	t.Helper()
	r2 := storagetest.New(t)
	pool := dbtest.New(t)
	quiet := slog.New(slog.DiscardHandler)
	engines, err := matching.DefaultRegistry()
	if err != nil {
		t.Fatal(err)
	}
	authSvc, err := auth.New(pool, quiet, nil, nil, auth.Config{})
	if err != nil {
		t.Fatal(err)
	}
	e := &env{pool: pool, uploads: storage.NewUploads(pool, r2, quiet)}
	e.posts = posts.New(pool, e.uploads, quiet)
	profiles := profile.New(pool, e.uploads, engines, quiet)
	r := chi.NewRouter()
	r.Use(authSvc.RequireSession, auth.RequireActive)
	e.uploads.Routes(r)
	profiles.Routes(r)
	r.Group(func(g chi.Router) {
		g.Use(profiles.RequireProfile)
		e.posts.Routes(g)
	})
	e.api = r
	return e
}

func (e *env) exec(t *testing.T, sql string, args ...any) {
	t.Helper()
	if _, err := e.pool.Exec(ctx, sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

type person struct{ token, account, human, id string }

func (e *env) person(t *testing.T, name string) person {
	t.Helper()
	p := person{token: "token-" + name}
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text, person_id::text`).Scan(&p.account, &p.human); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(p.token))
	e.exec(t, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, p.account, sum[:])
	var mine profile.Mine
	e.ok(t, p, "PUT", "/me/profile", profile.Input{Handle: name + ".lens", FirstName: "Amaya", LastName: "Perera", DateOfBirth: "1996-10-26", Gender: "female"}, &mine)
	p.id = mine.ID
	return p
}

func (e *env) verify(t *testing.T, p person) {
	t.Helper()
	e.exec(t, `UPDATE people SET verified_at = NOW(), legal_name = 'x', date_of_birth = '1996-10-26' WHERE id = $1`, p.human)
}

func (e *env) call(t *testing.T, p person, method, path string, body, out any) (int, httpx.Code) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Authorization", "Bearer "+p.token)
	rec := httptest.NewRecorder()
	e.api.ServeHTTP(rec, req)
	if rec.Code >= 400 {
		var b httpx.ErrorBody
		if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
			t.Fatalf("%s %s: %q", method, path, rec.Body)
		}
		return rec.Code, b.Error.Code
	}
	if out != nil {
		if err := json.Unmarshal(rec.Body.Bytes(), out); err != nil {
			t.Fatal(err)
		}
	}
	return rec.Code, ""
}

func (e *env) ok(t *testing.T, p person, method, path string, body, out any) {
	t.Helper()
	if status, code := e.call(t, p, method, path, body, out); status >= 300 {
		t.Fatalf("%s %s: %d %s", method, path, status, code)
	}
}

func (e *env) wantErr(t *testing.T, p person, method, path string, body any, status int, code httpx.Code) {
	t.Helper()
	if s, c := e.call(t, p, method, path, body, nil); s != status || c != code {
		t.Errorf("%s %s = %d %s, want %d %s", method, path, s, c, status, code)
	}
}

var m4a = append([]byte("\x00\x00\x00\x1cftypM4A \x00\x00\x00\x00M4A mp42isom"), make([]byte, 200)...)

func (e *env) upload(t *testing.T, p person, purpose storage.Purpose) string {
	t.Helper()
	body, kind := storagetest.JPEG(300), "image/jpeg"
	if purpose == storage.PostAudio {
		body, kind = m4a, "audio/mp4"
	}
	var up storage.Upload
	e.ok(t, p, "POST", "/uploads", storage.UploadRequest{Purpose: purpose, ContentType: kind, SizeBytes: int64(len(body))}, &up)
	if s := storagetest.Put(t, up, body); s != 200 {
		t.Fatalf("upload: %d", s)
	}
	return up.ID
}

func (e *env) input(t *testing.T, p person) posts.Input {
	t.Helper()
	return posts.Input{Caption: "Hello", Photos: []posts.InputPhoto{{UploadID: e.upload(t, p, storage.PostPhoto), Width: 1080, Height: 1920}}}
}

func (e *env) post(t *testing.T, p person) (out posts.Post) {
	t.Helper()
	e.ok(t, p, "POST", "/posts", e.input(t, p), &out)
	return out
}

func (e *env) feed(t *testing.T, p person, query string) (ids []string, next string) {
	t.Helper()
	var list posts.List
	e.ok(t, p, "GET", "/feed"+query, nil, &list)
	for _, x := range list.Posts {
		ids = append(ids, x.ID)
	}
	if list.NextCursor != nil {
		next = *list.NextCursor
	}
	return ids, next
}

func status(t *testing.T, url string) int {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	return resp.StatusCode
}

func TestPostWithPhotosAndSound(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	e.ok(t, a, "POST", "/me/photos", profile.AddPhotoRequest{UploadID: e.upload(t, a, storage.ProfilePhoto)}, nil)
	in := e.input(t, a)
	in.Caption = "  ආයුබෝවන් #galle\n"
	in.Photos = append(in.Photos, posts.InputPhoto{UploadID: e.upload(t, a, storage.PostPhoto), Width: 10, Height: 20})
	in.AudioUploadID = e.upload(t, a, storage.PostAudio)
	var made, seen posts.Post
	e.ok(t, a, "POST", "/posts", in, &made)
	e.ok(t, b, "GET", "/posts/"+made.ID, nil, &seen)
	if seen.Caption != "ආයුබෝවන් #galle" || len(seen.Photos) != 2 || seen.Photos[0].Width != 1080 || seen.Photos[1].Height != 20 ||
		seen.AudioURL == nil || seen.Author.PhotoURL == nil || seen.Author.FirstName != "Amaya" || seen.Author.Verified || seen.MyReaction != nil {
		t.Errorf("seen %+v", seen)
	}
	raw, _ := json.Marshal(seen)
	if strings.Contains(string(raw), "Perera") {
		t.Error("a post shows the last name")
	}
	for _, link := range []string{seen.Photos[0].URL, seen.Photos[1].URL, *seen.AudioURL, *seen.Author.PhotoURL} {
		if s := status(t, link); s != 200 {
			t.Errorf("%s: %d", link, s)
		}
	}
	e.wantErr(t, a, "POST", "/posts", in, 404, storage.CodeUploadNotFound) // files are used once

	e.wantErr(t, b, "DELETE", "/posts/"+made.ID, nil, 404, httpx.CodeNotFound)
	e.ok(t, a, "DELETE", "/posts/"+made.ID, nil, nil)
	e.wantErr(t, b, "GET", "/posts/"+made.ID, nil, 404, httpx.CodeNotFound)
	if err := e.uploads.CleanUp(ctx); err != nil {
		t.Fatal(err)
	}
	for _, link := range []string{seen.Photos[0].URL, seen.Photos[1].URL, *seen.AudioURL} {
		if s := status(t, link); s != 404 {
			t.Errorf("deleted file %s: %d", link, s)
		}
	}
}

func TestPostValidation(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	good := e.input(t, a)
	sound := e.upload(t, a, storage.PostAudio)
	for name, tc := range map[string]struct {
		change func(*posts.Input)
		status int
		code   httpx.Code
	}{
		"no photos":        {func(in *posts.Input) { in.Photos = nil }, 400, httpx.CodeInvalidRequest},
		"11 photos":        {func(in *posts.Input) { in.Photos = make([]posts.InputPhoto, 11) }, 400, httpx.CodeInvalidRequest},
		"no size":          {func(in *posts.Input) { in.Photos[0].Width = 0 }, 400, httpx.CodeInvalidRequest},
		"bad ID":           {func(in *posts.Input) { in.Photos[0].UploadID = "x" }, 400, httpx.CodeInvalidRequest},
		"long caption":     {func(in *posts.Input) { in.Caption = strings.Repeat("අ", 501) }, 400, httpx.CodeInvalidRequest},
		"sound as a photo": {func(in *posts.Input) { in.Photos[0].UploadID = sound }, 404, storage.CodeUploadNotFound},
		"photo as sound":   {func(in *posts.Input) { in.AudioUploadID = in.Photos[0].UploadID }, 404, storage.CodeUploadNotFound},
		"same photo twice": {func(in *posts.Input) { in.Photos = append(in.Photos, in.Photos[0]) }, 404, storage.CodeUploadNotFound},
	} {
		in := good
		in.Photos = append([]posts.InputPhoto{}, good.Photos...)
		tc.change(&in)
		t.Run(name, func(t *testing.T) { e.wantErr(t, a, "POST", "/posts", in, tc.status, tc.code) })
	}
	e.wantErr(t, b, "POST", "/posts", good, 404, storage.CodeUploadNotFound) // someone else's file
	e.ok(t, a, "POST", "/posts", good, nil)                                  // nothing above used it up
}

func TestFeedPages(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	// Several posts at the same instant must not be skipped or repeated.
	e.exec(t, `INSERT INTO posts (profile_id, created_at) SELECT $1, NOW() - (n / 3) * INTERVAL '1 minute' FROM generate_series(1, 25) n`, a.id)
	e.exec(t, `INSERT INTO post_media SELECT id, 0, id::text, 1, 1 FROM posts`)
	seen := map[string]bool{}
	query, pages := "", 0
	for {
		ids, next := e.feed(t, b, query)
		for _, id := range ids {
			if seen[id] {
				t.Fatalf("post %s twice", id)
			}
			seen[id] = true
		}
		pages++
		if pages == 1 { // a new post must not shift the following pages
			e.exec(t, `INSERT INTO posts (profile_id) VALUES ($1)`, a.id)
		}
		if next == "" {
			break
		}
		query = "?cursor=" + url.QueryEscape(next)
	}
	if len(seen) != 25 || pages != 3 {
		t.Errorf("%d posts in %d pages, want 25 in 3", len(seen), pages)
	}
	if ids, next := e.feed(t, b, "?limit=26"); len(ids) != 26 || next != "" {
		t.Errorf("a full last page: %d posts, next %q", len(ids), next)
	}
	for _, q := range []string{"?limit=0", "?limit=31", "?limit=x", "?cursor=%21", "?cursor=YWJj"} {
		e.wantErr(t, b, "GET", "/feed"+q, nil, 400, httpx.CodeInvalidRequest)
	}
}

func TestWhoSeesPosts(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	p := e.post(t, a)
	check := func(why string, visible bool) {
		t.Helper()
		want := 404
		if visible {
			want = 200
		}
		ids, _ := e.feed(t, b, "")
		if (len(ids) == 1) != visible {
			t.Errorf("%s: %d posts in the feed", why, len(ids))
		}
		for _, call := range [][2]string{{"GET", "/posts/" + p.ID}, {"PUT", "/posts/" + p.ID + "/reaction"}, {"PUT", "/profiles/" + a.id + "/follow"}, {"GET", "/profiles/" + a.id + "/posts"}, {"GET", "/profiles/" + a.id}} {
			if s, _ := e.call(t, b, call[0], call[1], posts.ReactionRequest{Reaction: "love"}, nil); s != want {
				t.Errorf("%s: %s %s = %d, want %d", why, call[0], call[1], s, want)
			}
		}
	}
	check("everyone", true)
	e.ok(t, a, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "verified"}, nil)
	check("verified only", false)
	e.verify(t, b)
	check("verified only, and they are", true)
	e.ok(t, a, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone", Paused: true}, nil)
	check("paused", false)
	if ids, _ := e.feed(t, a, ""); len(ids) != 1 {
		t.Error("paused people no longer see their own posts")
	}
	e.ok(t, a, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone"}, nil)
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, a.id, b.id)
	check("blocked", false)
	e.exec(t, `DELETE FROM blocks`)
	e.exec(t, `UPDATE accounts SET status = 'suspended' WHERE id = $1`, a.account)
	check("suspended", false)
	e.exec(t, `UPDATE accounts SET status = 'active'`)
	check("everyone again", true)
}

// The feed marks who fits, and hides nobody.
func TestFitsPreferences(t *testing.T) {
	e := newEnv(t)
	her, me := e.person(t, "amaya"), e.person(t, "ruwan") // she is a woman born in 1996
	e.post(t, her)
	e.exec(t, `UPDATE profile_details SET community = 'Tamil Hindu' WHERE profile_id = $1`, her.id)
	age := func(years int) { // on her birthday today
		e.exec(t, `UPDATE profiles SET date_of_birth = (NOW() AT TIME ZONE 'Asia/Colombo')::date - make_interval(years => $2) WHERE id = $1`, her.id, years)
	}
	check := func(why string, p profile.Preferences, want bool) {
		t.Helper()
		e.ok(t, me, "PUT", "/me/partner-preferences", p, nil)
		var list posts.List
		var them profile.Public
		e.ok(t, me, "GET", "/feed", nil, &list)
		e.ok(t, me, "GET", "/profiles/"+her.id, nil, &them)
		if len(list.Posts) != 1 || list.Posts[0].Author.Fits != want || them.Fits != want {
			t.Errorf("%s: %+v, on the profile %v, want %v", why, list.Posts, them.Fits, want)
		}
	}
	age(30)
	check("a bride of any age", profile.Preferences{Seeking: "bride", MinAge: 18, MaxAge: 99}, true)
	check("a groom", profile.Preferences{Seeking: "groom", MinAge: 18, MaxAge: 99}, false)
	check("the oldest age", profile.Preferences{Seeking: "bride", MinAge: 25, MaxAge: 30}, true)
	check("too old", profile.Preferences{Seeking: "bride", MinAge: 25, MaxAge: 29}, false)
	check("too young", profile.Preferences{Seeking: "bride", MinAge: 31, MaxAge: 40}, false)
	check("her community", profile.Preferences{Seeking: "bride", MinAge: 18, MaxAge: 99, Communities: []string{"Muslim", "tamil hindu"}}, true)
	check("another community", profile.Preferences{Seeking: "bride", MinAge: 18, MaxAge: 99, Communities: []string{"Muslim"}}, false)
	e.exec(t, `UPDATE profile_details SET community = '' WHERE profile_id = $1`, her.id)
	check("no community filled in", profile.Preferences{Seeking: "bride", MinAge: 18, MaxAge: 99, Communities: []string{"Muslim"}}, false)

	var own profile.Public
	e.ok(t, her, "PUT", "/me/partner-preferences", profile.Preferences{Seeking: "bride", MinAge: 18, MaxAge: 99}, nil)
	if e.ok(t, her, "GET", "/profiles/"+her.id, nil, &own); own.Fits {
		t.Error("nobody fits their own preferences")
	}
}

func TestHiddenPost(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	p := e.post(t, a)
	for range 2 {
		if err := e.posts.SetHidden(ctx, "admin", p.ID, true); err != nil {
			t.Fatal(err)
		}
	}
	e.wantErr(t, b, "GET", "/posts/"+p.ID, nil, 404, httpx.CodeNotFound)
	if ids, _ := e.feed(t, b, ""); len(ids) != 0 {
		t.Error("a hidden post is in the feed")
	}
	var mine posts.List
	e.ok(t, a, "GET", "/profiles/"+a.id+"/posts", nil, &mine)
	if len(mine.Posts) != 1 || !mine.Posts[0].Hidden {
		t.Errorf("the author sees %+v", mine.Posts)
	}
	if err := e.posts.SetHidden(ctx, "admin", p.ID, false); err != nil {
		t.Fatal(err)
	}
	e.ok(t, b, "GET", "/posts/"+p.ID, nil, nil)
	var n int
	if err := e.pool.QueryRow(ctx, `SELECT count(*) FROM admin_actions`).Scan(&n); err != nil || n != 2 {
		t.Errorf("%d actions recorded, want 2 (%v)", n, err)
	}
}

func TestReactionsAndFollows(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	p := e.post(t, a)
	path := "/posts/" + p.ID + "/reaction"
	var out posts.Reactions
	e.ok(t, b, "PUT", path, posts.ReactionRequest{Reaction: "love"}, &out)
	e.ok(t, b, "PUT", path, posts.ReactionRequest{Reaction: "wow"}, &out)
	if out.ReactionCount != 1 || *out.MyReaction != "wow" {
		t.Errorf("after changing: %+v", out)
	}
	e.wantErr(t, b, "PUT", path, posts.ReactionRequest{Reaction: "angry"}, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, b, "PUT", path, posts.ReactionRequest{}, 400, httpx.CodeInvalidRequest)

	var f posts.Following
	for range 2 { // repeating changes nothing
		e.ok(t, b, "PUT", "/profiles/"+a.id+"/follow", nil, &f)
	}
	if !f.Followed || f.Followers != 1 {
		t.Errorf("following: %+v", f)
	}
	e.wantErr(t, a, "PUT", "/profiles/"+a.id+"/follow", nil, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, a, "PUT", "/profiles/00000000-0000-0000-0000-000000000000/follow", nil, 404, httpx.CodeNotFound)
	var seen profile.Public
	e.ok(t, b, "GET", "/profiles/"+a.id, nil, &seen)
	if !seen.Followed || seen.Stats != (profile.Stats{Followers: 1, Posts: 1, Reactions: 1}) {
		t.Errorf("profile numbers: %+v", seen.Stats)
	}
	var post posts.Post
	e.ok(t, b, "GET", "/posts/"+p.ID, nil, &post)
	if !post.Author.Followed || post.MyReaction == nil {
		t.Errorf("post: %+v", post)
	}
	e.ok(t, b, "DELETE", path, nil, &out)
	e.ok(t, b, "DELETE", "/profiles/"+a.id+"/follow", nil, &f)
	if out.ReactionCount != 0 || f.Followed || f.Followers != 0 {
		t.Errorf("after removing: %+v %+v", out, f)
	}
}

func TestDailyLimits(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	// Four at the same moment: only three get through.
	inputs := make([]posts.Input, 4)
	for i := range inputs {
		inputs[i] = e.input(t, a)
	}
	var wg sync.WaitGroup
	var mu sync.Mutex
	codes := map[int]int{}
	for _, in := range inputs {
		wg.Go(func() {
			s, _ := e.call(t, a, "POST", "/posts", in, nil)
			mu.Lock()
			codes[s]++
			mu.Unlock()
		})
	}
	wg.Wait()
	if codes[200] != 3 || codes[429] != 1 {
		t.Errorf("results %v, want three posts and one refusal", codes)
	}
	e.verify(t, a)
	last := e.post(t, a)

	e.exec(t, `WITH p AS (INSERT INTO posts (profile_id, created_at) SELECT $1, NOW() - INTERVAL '2 days' FROM generate_series(1, 100) RETURNING id)
		INSERT INTO likes (post_id, profile_id) SELECT id, $2 FROM p`, a.id, b.id)
	e.wantErr(t, b, "PUT", "/posts/"+last.ID+"/reaction", posts.ReactionRequest{Reaction: "love"}, 429, posts.CodeDailyLimit)
	e.exec(t, `UPDATE likes SET created_at = NOW() - INTERVAL '25 hours'`)
	e.ok(t, b, "PUT", "/posts/"+last.ID+"/reaction", posts.ReactionRequest{Reaction: "love"}, nil)
}
