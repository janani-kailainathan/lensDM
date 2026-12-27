package profile

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/matching"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
)

var ctx = context.Background()

type env struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	svc     *Service
	router  http.Handler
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
	e.svc = New(pool, e.uploads, engines, quiet)
	r := chi.NewRouter()
	r.Use(authSvc.RequireSession, auth.RequireActive)
	e.uploads.Routes(r)
	e.svc.Routes(r)
	e.router = r
	return e
}

// person is someone signed in with a token.
type person struct{ token, id, account string }

func (e *env) person(t *testing.T, name string) person {
	t.Helper()
	p := person{token: "token-" + name}
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING person_id::text, id::text`).Scan(&p.id, &p.account); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(p.token))
	e.exec(t, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, p.account, sum[:])
	return p
}

func (e *env) exec(t *testing.T, sql string, args ...any) {
	t.Helper()
	if _, err := e.pool.Exec(ctx, sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

func (e *env) call(t *testing.T, p person, method, path string, body, out any) (int, httpx.Code) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Authorization", "Bearer "+p.token)
	rec := httptest.NewRecorder()
	e.router.ServeHTTP(rec, req)
	if rec.Code >= 400 {
		var b httpx.ErrorBody
		if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
			t.Fatalf("%s %s: body %q", method, path, rec.Body)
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
	if status, code := e.call(t, p, method, path, body, out); status != 200 {
		t.Fatalf("%s %s: %d %s", method, path, status, code)
	}
}

func (e *env) wantErr(t *testing.T, p person, method, path string, body any, status int, code httpx.Code) {
	t.Helper()
	if s, c := e.call(t, p, method, path, body, nil); s != status || c != code {
		t.Errorf("%s %s = %d %s, want %d %s", method, path, s, c, status, code)
	}
}

func input(handle string) Input {
	return Input{Handle: handle + ".lens", FirstName: "Amaya", LastName: "Perera", DateOfBirth: "1996-10-26", Gender: "female", City: "Galle"}
}

func (e *env) withProfile(t *testing.T, name string) (person, Mine) {
	t.Helper()
	p := e.person(t, name)
	var m Mine
	e.ok(t, p, "PUT", "/me/profile", input(name), &m)
	return p, m
}

func (e *env) verify(t *testing.T, p person) {
	t.Helper()
	e.exec(t, `UPDATE people SET verified_at = NOW(), legal_name = 'x', date_of_birth = '1996-10-26' WHERE id = $1`, p.id)
}

func (e *env) match(t *testing.T, a, b string) {
	t.Helper()
	e.exec(t, `WITH i AS (INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'accepted') RETURNING id)
		INSERT INTO matches (profile_a_id, profile_b_id, interest_id)
		SELECT LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), id FROM i`, a, b)
}

func TestCreateAndUpdateProfile(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "amaya")
	e.wantErr(t, p, "GET", "/me/profile", nil, 409, CodeProfileRequired)

	in := input("")
	in.Handle = " Amaya.P.lens "
	in.FirstName = "  Amaya   Nethmi "
	var m Mine
	e.ok(t, p, "PUT", "/me/profile", in, &m)
	if m.Handle != "amaya.p.lens" || m.FirstName != "Amaya Nethmi" || m.DateOfBirth != "1996-10-26" || m.Status != "active" || m.Photos == nil {
		t.Errorf("created %+v", m)
	}
	var prefs Preferences
	e.ok(t, p, "GET", "/me/partner-preferences", nil, &prefs)
	if prefs.Seeking != "groom" || prefs.MinAge != 18 {
		t.Errorf("default preferences %+v", prefs)
	}

	in.City = "Kandy"
	var again Mine
	e.ok(t, p, "PUT", "/me/profile", in, &again)
	if again.ID != m.ID || again.City != "Kandy" {
		t.Errorf("updated %+v", again)
	}
	other := e.person(t, "other")
	e.wantErr(t, other, "PUT", "/me/profile", input("AMAYA.P"), 409, CodeHandleTaken)
}

func TestSimultaneousProfileCreation(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "amaya")
	var wg sync.WaitGroup
	for range 4 {
		wg.Go(func() {
			if _, err := e.svc.Save(ctx, p.account, p.id, input("amaya")); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
}

func TestFreeUsername(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "new") // without a profile, as in sign-up
	want := func(name, username string) {
		t.Helper()
		var got FreeUsername
		e.ok(t, p, "GET", "/usernames/free?name="+name, nil, &got)
		if got.Username != username || !handleFormat.MatchString(got.Username) {
			t.Errorf("%s: got %q, want %q", name, got.Username, username)
		}
	}
	want("amaya", "amaya.lens")
	want("support", "support2.lens")
	want("al", "al2.lens") // al alone is too short
	want("a", "a10.lens")
	want(strings.Repeat("a", 20), strings.Repeat("a", 20)+".lens")
	_, m := e.withProfile(t, "amaya")
	e.exec(t, `UPDATE profiles SET handle = 'amaya.lens' WHERE id = $1`, m.ID)
	want("amaya", "amaya2.lens")

	// The first accounts keep a username without the ending, but can't choose another one.
	old, o := e.withProfile(t, "old")
	e.exec(t, `UPDATE profiles SET handle = 'old' WHERE id = $1`, o.ID)
	in := input("x")
	in.Handle = "old"
	e.ok(t, old, "PUT", "/me/profile", in, nil)
	in.Handle = "older"
	e.wantErr(t, old, "PUT", "/me/profile", in, 400, httpx.CodeInvalidRequest)
	for _, bad := range []string{"", "Amaya", "a.b", "a%20b", strings.Repeat("a", 21)} {
		e.wantErr(t, p, "GET", "/usernames/free?name="+bad, nil, 400, httpx.CodeInvalidRequest)
	}
}

func TestProfileValidation(t *testing.T) {
	e := newEnv(t)
	e.svc.now = func() time.Time { return time.Date(2026, 12, 25, 19, 0, 0, 0, time.UTC) } // already the 26th in Sri Lanka
	p := e.person(t, "x")
	for name, tc := range map[string]struct {
		change func(*Input)
		status int
		code   httpx.Code
	}{
		"17 years old":     {func(in *Input) { in.DateOfBirth = "2008-12-27" }, 403, CodeUnderage},
		"born tomorrow":    {func(in *Input) { in.DateOfBirth = "2026-12-27" }, 400, httpx.CodeInvalidRequest},
		"not a date":       {func(in *Input) { in.DateOfBirth = "1996-02-30" }, 400, httpx.CodeInvalidRequest},
		"reserved handle":  {func(in *Input) { in.Handle = "lensdm_" }, 409, CodeHandleTaken},
		"reserved, .lens":  {func(in *Input) { in.Handle = "admin.lens" }, 409, CodeHandleTaken},
		"bad handle":       {func(in *Input) { in.Handle = "a b.lens" }, 400, httpx.CodeInvalidRequest},
		"without .lens":    {func(in *Input) { in.Handle = "amaya" }, 400, httpx.CodeInvalidRequest},
		"only .lens":       {func(in *Input) { in.Handle = ".lens" }, 400, httpx.CodeInvalidRequest},
		"no first name":    {func(in *Input) { in.FirstName = " " }, 400, httpx.CodeInvalidRequest},
		"unknown gender":   {func(in *Input) { in.Gender = "x" }, 400, httpx.CodeInvalidRequest},
		"long bio":         {func(in *Input) { in.Bio = strings.Repeat("අ", 501) }, 400, httpx.CodeInvalidRequest},
		"null byte in bio": {func(in *Input) { in.Bio = "a\x00b" }, 400, httpx.CodeInvalidRequest},
		"18 today":         {func(in *Input) { in.DateOfBirth = "2008-12-26" }, 200, ""},
		"Sinhala name":     {func(in *Input) { in.FirstName, in.Bio = "අමායා", strings.Repeat("අ", 500) }, 200, ""},
	} {
		t.Run(name, func(t *testing.T) {
			in := input("fine")
			tc.change(&in)
			if s, c := e.call(t, p, "PUT", "/me/profile", in, nil); s != tc.status || c != tc.code {
				t.Errorf("%d %s, want %d %s", s, c, tc.status, tc.code)
			}
		})
	}
}

func TestVerifiedDetailsAreLocked(t *testing.T) {
	e := newEnv(t)
	p, _ := e.withProfile(t, "amaya")
	e.verify(t, p)
	for _, change := range []func(*Input){
		func(in *Input) { in.FirstName = "Else" }, func(in *Input) { in.LastName = "Else" },
		func(in *Input) { in.DateOfBirth = "1990-01-01" }, func(in *Input) { in.Gender = "male" },
	} {
		in := input("amaya")
		change(&in)
		e.wantErr(t, p, "PUT", "/me/profile", in, 409, CodeLocked)
	}
	in := input("new.handle")
	in.Job = "Chef"
	e.ok(t, p, "PUT", "/me/profile", in, nil)
}

func TestWhatOthersSee(t *testing.T) {
	e := newEnv(t)
	a, mine := e.withProfile(t, "amaya")
	b, theirs := e.withProfile(t, "ruwan")
	path := "/profiles/" + mine.ID

	var raw map[string]any
	e.ok(t, b, "GET", path, nil, &raw)
	if raw["first_name"] != "Amaya" || raw["last_name"] != nil || raw["matched"] != false {
		t.Errorf("before a match: %v", raw)
	}
	if text, _ := json.Marshal(raw); strings.Contains(string(text), "Perera") || strings.Contains(string(text), "1996") {
		t.Errorf("leaks the full name or date of birth: %s", text)
	}

	settings := func(visible string, paused bool) {
		t.Helper()
		e.ok(t, a, "PUT", "/me/settings", Settings{Language: "ta", VisibleTo: visible, Paused: paused}, nil)
	}
	hidden := func(why string) {
		t.Helper()
		if s, _ := e.call(t, b, "GET", path, nil, nil); s != 404 {
			t.Errorf("%s: %d, want 404", why, s)
		}
	}
	settings("verified", false)
	hidden("only verified people")
	e.verify(t, b)
	e.ok(t, b, "GET", path, nil, nil)
	settings("matches", false)
	hidden("only matches")
	settings("everyone", true)
	hidden("paused")

	e.match(t, mine.ID, theirs.ID)
	var p Public
	e.ok(t, b, "GET", path, nil, &p) // paused, but matched
	if p.LastName == nil || *p.LastName != "Perera" || !p.Matched {
		t.Errorf("after a match: %+v", p)
	}
	e.exec(t, `UPDATE matches SET ended_at = NOW(), end_reason = 'unmatch'`)
	settings("everyone", false)
	e.ok(t, b, "GET", path, nil, &p)
	if p.LastName != nil {
		t.Error("full name still shown after unmatching")
	}

	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, mine.ID, theirs.ID)
	hidden("blocked")
	if s, _ := e.call(t, a, "GET", "/profiles/"+theirs.ID, nil, nil); s != 404 {
		t.Errorf("the blocker still sees them: %d", s)
	}
	e.exec(t, `DELETE FROM blocks`)
	e.exec(t, `UPDATE accounts SET status = 'suspended' WHERE id = $1`, a.account)
	hidden("suspended")
	e.exec(t, `UPDATE accounts SET status = 'active'`)
	e.exec(t, `UPDATE profiles SET status = 'hidden' WHERE id = $1`, mine.ID)
	hidden("hidden by a moderator")
	settings("everyone", false)
	hidden("a moderator's decision undone through settings")
	hidden("still")
	for _, id := range []string{"nope", "00000000-0000-0000-0000-000000000000"} {
		if s, _ := e.call(t, b, "GET", "/profiles/"+id, nil, nil); s != 404 {
			t.Errorf("profile %s: %d", id, s)
		}
	}
}

func (e *env) upload(t *testing.T, p person) string {
	t.Helper()
	photo := storagetest.JPEG(500)
	var up storage.Upload
	e.ok(t, p, "POST", "/uploads", storage.UploadRequest{Purpose: storage.ProfilePhoto, ContentType: "image/jpeg", SizeBytes: 500}, &up)
	if s := storagetest.Put(t, up, photo); s != 200 {
		t.Fatalf("upload: %d", s)
	}
	return up.ID
}

func TestPhotos(t *testing.T) {
	e := newEnv(t)
	p, mine := e.withProfile(t, "amaya")
	viewer, _ := e.withProfile(t, "ruwan")
	var list PhotosResponse
	for range maxPhotos {
		e.ok(t, p, "POST", "/me/photos", AddPhotoRequest{e.upload(t, p)}, &list)
	}
	e.wantErr(t, p, "POST", "/me/photos", AddPhotoRequest{e.upload(t, p)}, 409, CodePhotoLimit)
	e.wantErr(t, viewer, "POST", "/me/photos", AddPhotoRequest{e.upload(t, p)}, 404, storage.CodeUploadNotFound)

	// Last becomes first.
	ids := []string{list.Photos[5].ID, list.Photos[0].ID, list.Photos[1].ID, list.Photos[2].ID, list.Photos[3].ID, list.Photos[4].ID}
	e.ok(t, p, "PUT", "/me/photos/order", OrderPhotosRequest{ids}, &list)
	for i, id := range ids {
		if list.Photos[i].ID != id {
			t.Fatalf("order = %+v, want %v", list.Photos, ids)
		}
	}
	e.wantErr(t, p, "PUT", "/me/photos/order", OrderPhotosRequest{ids[:5]}, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, viewer, "DELETE", "/me/photos/"+ids[0], nil, 404, httpx.CodeNotFound)
	e.ok(t, p, "DELETE", "/me/photos/"+ids[0], nil, &list)
	if len(list.Photos) != 5 || list.Photos[0].ID != ids[1] {
		t.Errorf("after deleting: %+v", list.Photos)
	}

	// A verified person cannot swap in new photos without review.
	e.verify(t, p)
	e.ok(t, p, "POST", "/me/photos", AddPhotoRequest{e.upload(t, p)}, &list)
	added := list.Photos[5]
	if added.Status != photoPending {
		t.Errorf("new photo of a verified person is %s", added.Status)
	}
	var seen Public
	e.ok(t, viewer, "GET", "/profiles/"+mine.ID, nil, &seen)
	if len(seen.PhotoURLs) != 5 {
		t.Errorf("others see %d photos, want the 5 approved", len(seen.PhotoURLs))
	}
}

var jaffna = Birth{NameAtBirth: "Meena Rajan", BirthTime: "00:15", BirthPlace: "Jaffna", Timezone: "Asia/Colombo", Latitude: 9.6615, Longitude: 80.0255}

func TestHoroscope(t *testing.T) {
	e := newEnv(t)
	p, _ := e.withProfile(t, "meena")
	e.wantErr(t, p, "GET", "/me/horoscope", nil, 404, httpx.CodeNotFound)
	var h Horoscope
	e.ok(t, p, "PUT", "/me/horoscope", jaffna, &h)
	if h.DateOfBirth != "1996-10-26" || h.Birth.BirthTime != "00:15:00" || h.Birth.VisibleTo != "matches" ||
		h.Charts.VedicThiru.NakshatraName == "" || !h.Charts.Birth.Ambiguous { // clocks went back that night
		t.Errorf("horoscope = %+v", h.Birth)
	}

	// A new date of birth means new charts.
	before := h.Charts.VedicThiru.Nakshatra
	in := input("meena")
	in.DateOfBirth = "1996-11-01"
	e.ok(t, p, "PUT", "/me/profile", in, nil)
	e.ok(t, p, "GET", "/me/horoscope", nil, &h)
	if h.DateOfBirth != "1996-11-01" || h.Charts.VedicThiru.Nakshatra == before {
		t.Errorf("charts were not recomputed: %s, nakshatra %d", h.DateOfBirth, h.Charts.VedicThiru.Nakshatra)
	}

	// Charts from older engines are refreshed when read.
	want := h.Charts.VedicThiru.Nakshatra
	e.exec(t, `UPDATE charts SET versions = '{}', thirukanitham = '{}'`)
	e.ok(t, p, "GET", "/me/horoscope", nil, &h)
	if h.Charts.VedicThiru.Nakshatra != want {
		t.Error("outdated charts were not refreshed")
	}

	for name, change := range map[string]func(*Birth){
		"time":     func(b *Birth) { b.BirthTime = "25:00" },
		"no time":  func(b *Birth) { b.BirthTime = "" },
		"zone":     func(b *Birth) { b.Timezone = "Mars/Base" },
		"latitude": func(b *Birth) { b.Latitude = 91 },
		"name":     func(b *Birth) { b.NameAtBirth = "மீனா" },
		"offset":   func(b *Birth) { b.UTCOffset = "+01:00" },
		"visible":  func(b *Birth) { b.VisibleTo = "everyone" },
	} {
		b := jaffna
		change(&b)
		if s, c := e.call(t, p, "PUT", "/me/horoscope", b, nil); s != 400 || c != httpx.CodeInvalidRequest {
			t.Errorf("bad %s: %d %s", name, s, c)
		}
	}
}

func TestPreferencesAndSettings(t *testing.T) {
	e := newEnv(t)
	p, _ := e.withProfile(t, "amaya")
	good := Preferences{Seeking: "groom", MinAge: 25, MaxAge: 35, Communities: []string{" Tamil Hindu ", ""},
		PreferredEngines: []matching.EngineID{matching.EngineNumerology}, Dealbreakers: matching.Dealbreakers{MinPoruthams: 6}, NumerologySystem: "CHALDEAN"}
	var got Preferences
	e.ok(t, p, "PUT", "/me/partner-preferences", good, &got)
	if len(got.Communities) != 1 || got.Communities[0] != "Tamil Hindu" || got.Dealbreakers.MinPoruthams != 6 || !got.Dealbreakers.SevvaiRequired() || got.NumerologySystem != "CHALDEAN" {
		t.Errorf("saved %+v", got)
	}
	for name, change := range map[string]func(*Preferences){
		"under 18": func(p *Preferences) { p.MinAge = 17 }, "reversed": func(p *Preferences) { p.MaxAge = 20 },
		"engine": func(p *Preferences) { p.PreferredEngines = []matching.EngineID{"PORONDAM"} }, "seeking": func(p *Preferences) { p.Seeking = "" },
		"poruthams": func(p *Preferences) { p.Dealbreakers.MinPoruthams = 11 },
	} {
		bad := good
		change(&bad)
		if s, _ := e.call(t, p, "PUT", "/me/partner-preferences", bad, nil); s != 400 {
			t.Errorf("%s: %d, want 400", name, s)
		}
	}
	var settings Settings
	e.ok(t, p, "GET", "/me/settings", nil, &settings)
	if settings.Language != "mul" {
		t.Errorf("a new profile starts in %q", settings.Language)
	}
	for _, language := range []string{"en", "ta", "si", "mul"} {
		e.ok(t, p, "PUT", "/me/settings", Settings{Language: language, VisibleTo: "everyone"}, &settings)
		if settings.Language != language {
			t.Errorf("saved %q, got %q", language, settings.Language)
		}
	}
	e.wantErr(t, p, "PUT", "/me/settings", Settings{Language: "fr", VisibleTo: "everyone"}, 400, httpx.CodeInvalidRequest)
}
