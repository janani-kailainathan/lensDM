package admin_test

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/admin"
	"lensdm/internal/auth"
	"lensdm/internal/connections"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/matching"
	"lensdm/internal/plans"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/secret"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
	"lensdm/internal/verification"
)

var ctx = context.Background()

type env struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	verify  *verification.Service
	hasher  *secret.Hasher
	deps    admin.Deps
	api     http.Handler
	site    http.Handler
}

func newEnv(t *testing.T) *env {
	t.Helper()
	r2 := storagetest.New(t)
	pool := dbtest.New(t)
	quiet := slog.New(slog.DiscardHandler)
	hasher, err := secret.NewHasher(bytes.Repeat([]byte{7}, 32))
	if err != nil {
		t.Fatal(err)
	}
	engines, err := matching.DefaultRegistry()
	if err != nil {
		t.Fatal(err)
	}
	authSvc, err := auth.New(pool, quiet, nil, hasher, auth.Config{})
	if err != nil {
		t.Fatal(err)
	}
	e := &env{pool: pool, uploads: storage.NewUploads(pool, r2, quiet), hasher: hasher}
	profiles := profile.New(pool, e.uploads, engines, quiet)
	e.verify = verification.New(pool, e.uploads, hasher, quiet)
	hub := live.NewHub(pool, quiet)
	pusher, err := push.New(pool, quiet, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	e.deps = admin.Deps{Pool: pool, Logger: quiet, R2: r2, Auth: authSvc, Profiles: profiles, Verify: e.verify, Posts: posts.New(pool, e.uploads, quiet), Reports: connections.New(pool, e.uploads, profiles, hub, pusher, quiet), Plans: plans.New(pool, quiet, nil, nil)}
	if e.site, err = admin.New(e.deps, admin.Config{}); err != nil {
		t.Fatal(err)
	}
	r := chi.NewRouter()
	r.Use(authSvc.RequireSession, auth.RequireActive)
	e.uploads.Routes(r)
	profiles.Routes(r)
	e.verify.Routes(r)
	e.api = r
	return e
}

func (e *env) exec(t *testing.T, sql string, args ...any) {
	t.Helper()
	if _, err := e.pool.Exec(ctx, sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

func (e *env) one(t *testing.T, sql string, args ...any) (s string) {
	t.Helper()
	if err := e.pool.QueryRow(ctx, sql, args...).Scan(&s); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
	return s
}

// --- Someone using the app

type person struct{ token, account, id string }

func (e *env) person(t *testing.T, name string) person {
	t.Helper()
	p := person{token: "token-" + name}
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text, person_id::text`).Scan(&p.account, &p.id); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(p.token))
	e.exec(t, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, p.account, sum[:])
	e.exec(t, `INSERT INTO login_methods (account_id, type, value, email) VALUES ($1, 'apple', $2, $3)`, p.account, "apple-"+name, name+"@example.com")
	return p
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
	if status, code := e.call(t, p, method, path, body, out); status != 200 {
		t.Fatalf("%s %s: %d %s", method, path, status, code)
	}
}

var mp4 = append([]byte("\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom"), make([]byte, 400)...)

func (e *env) upload(t *testing.T, p person, purpose storage.Purpose) string {
	t.Helper()
	body, kind := storagetest.JPEG(300), "image/jpeg"
	if purpose == storage.VerificationVideo {
		body, kind = mp4, "video/mp4"
	}
	var up storage.Upload
	e.ok(t, p, "POST", "/uploads", storage.UploadRequest{Purpose: purpose, ContentType: kind, SizeBytes: int64(len(body))}, &up)
	if s := storagetest.Put(t, up, body); s != 200 {
		t.Fatalf("upload: %d", s)
	}
	return up.ID
}

func (e *env) addPhoto(t *testing.T, p person) {
	t.Helper()
	e.ok(t, p, "POST", "/me/photos", profile.AddPhotoRequest{UploadID: e.upload(t, p, storage.ProfilePhoto)}, nil)
}

func (e *env) withProfile(t *testing.T, name string) person {
	t.Helper()
	p := e.person(t, name)
	e.ok(t, p, "PUT", "/me/profile", profile.Input{Handle: name + ".lens", FirstName: "Amaya", LastName: "Perera", DateOfBirth: "1996-10-26", Gender: "female"}, nil)
	e.addPhoto(t, p)
	return p
}

const amayaIC = "199680001234" // a woman born 26 October 1996

func (e *env) input(t *testing.T, p person, number string) verification.Input {
	t.Helper()
	return verification.Input{DocumentType: "ic", Country: "LK", DocumentNumber: number,
		FrontUploadID: e.upload(t, p, storage.VerificationPhoto), BackUploadID: e.upload(t, p, storage.VerificationPhoto),
		VideoUploadID: e.upload(t, p, storage.VerificationVideo)}
}

func (e *env) submit(t *testing.T, p person, number string) (requestID string) {
	t.Helper()
	e.ok(t, p, "POST", "/me/verification/code", nil, nil)
	var out verification.Status
	e.ok(t, p, "POST", "/me/verification", e.input(t, p, number), &out)
	return out.Request.ID
}

// --- The reviewer

func (e *env) visit(t *testing.T, method, path string, form url.Values, edit ...func(*http.Request)) (int, string, http.Header) {
	t.Helper()
	req := httptest.NewRequest(method, "http://localhost:8081"+path, strings.NewReader(form.Encode()))
	req.RemoteAddr = "127.0.0.1:50000"
	if form != nil {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	for _, f := range edit {
		f(req)
	}
	rec := httptest.NewRecorder()
	e.site.ServeHTTP(rec, req)
	return rec.Code, rec.Body.String(), rec.Header()
}

func (e *env) page(t *testing.T, path string) string {
	t.Helper()
	status, body, _ := e.visit(t, "GET", path, nil)
	if status != 200 {
		t.Fatalf("GET %s: %d %s", path, status, body)
	}
	return body
}

var hidden = regexp.MustCompile(`<input type="hidden" name="(\w+)" value="([^"]*)">`)

// approval opens the page and fills in the form, as a browser would.
func (e *env) approval(t *testing.T, id, number string) url.Values {
	t.Helper()
	form := url.Values{"legal_name": {"Amaya Nethmi Perera"}, "date_of_birth": {"1996-10-26"}, "number": {number}}
	for _, m := range hidden.FindAllStringSubmatch(e.page(t, "/requests/"+id), -1) {
		form.Add(m[1], m[2])
	}
	return form
}

func (e *env) post(t *testing.T, path string, form url.Values, want int, text string) {
	t.Helper()
	status, body, _ := e.visit(t, "POST", path, form)
	if status != want || !strings.Contains(body, text) {
		t.Errorf("POST %s = %d, want %d with %q\n%s", path, status, want, text, body)
	}
}

func (e *env) verified(t *testing.T, p person, name string) person {
	t.Helper()
	id := e.submit(t, p, name)
	e.post(t, "/requests/"+id+"/approve", e.approval(t, id, name), 303, "")
	return p
}

func TestVerificationFromAppToApproval(t *testing.T) {
	e := newEnv(t)
	p := e.withProfile(t, "amaya")
	var st verification.Status
	e.ok(t, p, "GET", "/me/verification", nil, &st)
	if st.Verified || st.Request != nil {
		t.Errorf("at first: %+v", st)
	}
	in := e.input(t, p, "968001234V") // the old form of amayaIC
	if s, c := e.call(t, p, "POST", "/me/verification", in, nil); s != 409 || c != verification.CodeCodeExpired {
		t.Errorf("without a code: %d %s", s, c)
	}
	var code verification.Code
	e.ok(t, p, "POST", "/me/verification/code", nil, &code)
	e.ok(t, p, "POST", "/me/verification", in, &st)
	if st.Request.Status != "pending" {
		t.Errorf("after sending: %+v", st.Request)
	}
	if s, c := e.call(t, p, "POST", "/me/verification", e.input(t, p, amayaIC), nil); s != 409 || c != verification.CodePending {
		t.Errorf("a second request: %d %s", s, c)
	}

	id := st.Request.ID
	if !strings.Contains(e.page(t, "/"), "/requests/"+id) {
		t.Error("the request is not in the queue")
	}
	if body := e.page(t, "/requests/"+id); !strings.Contains(body, code.Code) || strings.Contains(body, amayaIC) {
		t.Error("the page must show the code, and must not show the ID number")
	}
	for _, file := range []string{"front", "back", "video"} {
		status, _, h := e.visit(t, "GET", "/requests/"+id+"/"+file, nil)
		if status != 302 {
			t.Fatalf("%s: %d", file, status)
		}
		resp, err := http.Get(h.Get("Location"))
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != 200 {
			t.Errorf("signed link to %s: %d", file, resp.StatusCode)
		}
		plain, _, _ := strings.Cut(h.Get("Location"), "?")
		if resp, err = http.Get(plain); err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != 403 {
			t.Errorf("%s without a signature: %d, want 403", file, resp.StatusCode)
		}
	}
	if n := e.one(t, `SELECT count(*)::text FROM verification_views WHERE viewer = 'dev'`); n != "3" {
		t.Errorf("%s views recorded, want 3", n)
	}

	form := e.approval(t, id, amayaIC)
	e.addPhoto(t, p) // after the reviewer opened the page
	// This document had its free month on an account that was deleted.
	e.exec(t, `INSERT INTO used_trials (type, value_hash, trial_ends_at) SELECT type, number_hash, NOW() - INTERVAL '3 days' FROM identity_docs`)
	e.post(t, "/requests/"+id+"/approve", form, 303, "")
	if e.one(t, `SELECT (plan_until < NOW())::text FROM accounts WHERE id = $1`, p.account) != "true" {
		t.Error("a second free month with the same document")
	}
	e.exec(t, `UPDATE accounts SET trial_ends_at = NOW() + INTERVAL '1 month'`)
	e.exec(t, `INSERT INTO subscriptions (account_id, plan, source, external_id, transaction_id, expires_at, signed_at, renews) SELECT id, 'basic', 'apple', '2000000999', 't', NOW() + INTERVAL '1 month', NOW(), FALSE FROM accounts WHERE id = $1`, p.account)
	if page := e.page(t, "/accounts/"+p.account); !strings.Contains(page, "apple 2000000999") || !strings.Contains(page, "does not renew") {
		t.Error("the account page does not show the plan")
	}
	e.ok(t, p, "GET", "/me/verification", nil, &st)
	if !st.Verified || st.Request.Status != "approved" {
		t.Errorf("after approval: %+v", st)
	}
	var mine profile.Mine
	e.ok(t, p, "GET", "/me/profile", nil, &mine)
	if !mine.Verified || mine.Photos[0].Status != "approved" || mine.Photos[1].Status != "pending" {
		t.Errorf("photos after approval: %+v", mine.Photos)
	}
	e.post(t, "/requests/"+id+"/approve", form, 422, "already decided")
	if s, c := e.call(t, p, "POST", "/me/verification", e.input(t, p, amayaIC), nil); s != 409 || c != verification.CodeAlready {
		t.Errorf("verifying the same document type twice: %d %s", s, c)
	}
	if n := e.one(t, `SELECT count(*)::text FROM admin_actions WHERE action = 'approve_verification' AND admin = 'dev' AND details::text NOT LIKE '%Nethmi%'`); n != "1" {
		t.Error("the approval was not recorded properly")
	}

	// Their pending photo is reviewed on its own page.
	photo := mine.Photos[1].ID
	if !strings.Contains(e.page(t, "/photos"), photo) {
		t.Error("the new photo is not on the photos page")
	}
	e.post(t, "/photos/"+photo, url.Values{"decision": {"approve"}}, 303, "")
	e.addPhoto(t, p)
	e.ok(t, p, "GET", "/me/profile", nil, &mine)
	e.post(t, "/photos/"+mine.Photos[2].ID, url.Values{"decision": {"remove"}}, 303, "")
	e.ok(t, p, "GET", "/me/profile", nil, &mine)
	if len(mine.Photos) != 2 || mine.Photos[1].Status != "approved" {
		t.Errorf("after photo review: %+v", mine.Photos)
	}
}

func TestApprovalMistakesAreCaught(t *testing.T) {
	e := newEnv(t)
	p := e.withProfile(t, "amaya")
	id := e.submit(t, p, amayaIC)
	path := "/requests/" + id + "/approve"
	for name, tc := range map[string]struct {
		field, value, text string
	}{
		"other birthday":   {"date_of_birth", "1996-10-27", "born 1996-10-26"},
		"no name":          {"legal_name", " ", "full name"},
		"misread number":   {"number", "199680001235", "not the one the person typed"},
		"someone else's":   {"number", "199630001234", "someone male born 1996-10-26"},
		"not a number":     {"number", "123", "IC number must be"},
		"profile changed":  {"seen", "Other|Name|female", "profile changed"},
		"invalid birthday": {"date_of_birth", "x", "type the date of birth"},
	} {
		t.Run(name, func(t *testing.T) {
			form := e.approval(t, id, amayaIC)
			form.Set(tc.field, tc.value)
			e.post(t, path, form, 422, tc.text)
		})
	}
	form := e.approval(t, id, "199680001235")
	form.Set("confirmed", "on")
	e.post(t, path, form, 303, "")
	want := e.hasher.Hash("ic", "LK:199680001235")
	if n := e.one(t, `SELECT count(*)::text FROM identity_docs WHERE status = 'approved' AND number_hash = $1`, want); n != "1" {
		t.Error("the number on the document was not the one stored")
	}
}

func TestRejection(t *testing.T) {
	e := newEnv(t)
	p := e.withProfile(t, "amaya")
	id := e.submit(t, p, amayaIC)
	e.post(t, "/requests/"+id+"/reject", url.Values{"reason": {"made_up"}}, 422, "choose a reason")
	e.post(t, "/requests/"+id+"/reject", url.Values{"reason": {"wrong_code"}, "note": {"said 1234"}}, 303, "")
	var st verification.Status
	e.ok(t, p, "GET", "/me/verification", nil, &st)
	if st.Verified || st.Request.Status != "rejected" || st.Request.Reason == nil || *st.Request.Reason != "wrong_code" {
		t.Errorf("after rejection: %+v", st.Request)
	}
	e.verified(t, p, amayaIC) // may try again

	// The files are erased 30 days after the decision.
	key := e.one(t, `SELECT document_front_key FROM verification_requests WHERE id = $1`, id)
	if err := e.verify.CleanUp(ctx); err != nil {
		t.Fatal(err)
	}
	if status, _, _ := e.visit(t, "GET", "/requests/"+id+"/front", nil); status != 302 {
		t.Errorf("files gone too early: %d", status)
	}
	e.exec(t, `UPDATE verification_requests SET reviewed_at = NOW() - INTERVAL '31 days' WHERE id = $1`, id)
	link, err := e.uploads.PrivateURL(ctx, storage.Verification, key)
	if err != nil {
		t.Fatal(err)
	}
	if err := e.verify.CleanUp(ctx); err != nil {
		t.Fatal(err)
	}
	if err := e.uploads.CleanUp(ctx); err != nil {
		t.Fatal(err)
	}
	resp, err := http.Get(link)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 404 {
		t.Errorf("ID photo still stored: %d", resp.StatusCode)
	}
	if status, _, _ := e.visit(t, "GET", "/requests/"+id+"/front", nil); status != 404 {
		t.Errorf("erased file: %d", status)
	}
	if !strings.Contains(e.page(t, "/requests/"+id), "erased") {
		t.Error("the page does not say that the files are gone")
	}
}

func TestSubmissionRules(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "new")
	in := e.input(t, p, amayaIC)
	e.ok(t, p, "POST", "/me/verification/code", nil, nil)
	want := func(why string, in verification.Input, status int, code httpx.Code) {
		t.Helper()
		if s, c := e.call(t, p, "POST", "/me/verification", in, nil); s != status || c != code {
			t.Errorf("%s: %d %s, want %d %s", why, s, c, status, code)
		}
	}
	want("no profile", in, 409, profile.CodeProfileRequired)
	e.ok(t, p, "PUT", "/me/profile", profile.Input{Handle: "new.lens", FirstName: "A", DateOfBirth: "1996-10-26", Gender: "female"}, nil)
	want("no photo", in, 409, verification.CodePhotoRequired)
	e.addPhoto(t, p)
	bad := in
	bad.BackUploadID = ""
	want("one side of an IC", bad, 400, httpx.CodeInvalidRequest)
	bad = in
	bad.VideoUploadID = in.FrontUploadID
	want("a photo as the video", bad, 404, storage.CodeUploadNotFound)
	e.exec(t, `UPDATE verification_codes SET expires_at = NOW() - INTERVAL '1 second'`)
	want("an old code", in, 409, verification.CodeCodeExpired)
	e.ok(t, p, "POST", "/me/verification/code", nil, nil)
	e.exec(t, `WITH d AS (INSERT INTO identity_docs (person_id, type, country, number_hash, status) VALUES ($1, 'ic', 'LK', 'x', 'rejected') RETURNING id)
		INSERT INTO verification_requests (person_id, identity_doc_id, status, spoken_code, document_front_key, selfie_video_key)
		SELECT $1, d.id, 'rejected', '1', 'a', 'b' FROM d, generate_series(1, 5)`, p.id)
	want("a sixth request in a week", in, 429, auth.CodeRateLimited)
}

func TestImpersonationWithARealIC(t *testing.T) {
	e := newEnv(t)
	impostor := e.verified(t, e.withProfile(t, "impostor"), amayaIC)
	owner := e.withProfile(t, "owner")
	id := e.submit(t, owner, amayaIC) // the app gives no hint that the IC is in use

	if body := e.page(t, "/requests/"+id); !strings.Contains(body, "already verified with this document") || !strings.Contains(body, impostor.account) {
		t.Error("the reviewer is not warned")
	}
	e.post(t, "/requests/"+id+"/approve", e.approval(t, id, amayaIC), 422, "another account is already verified")

	account := "/accounts/" + impostor.account
	e.post(t, account+"/revoke", url.Values{"reason": {" "}}, 422, "write why")
	e.post(t, account+"/revoke", url.Values{"reason": {"not their IC"}}, 303, "")
	e.post(t, account+"/status", url.Values{"status": {"banned"}, "reason": {"impersonation"}}, 303, "")
	e.post(t, "/requests/"+id+"/approve", e.approval(t, id, amayaIC), 303, "")

	var st verification.Status
	e.ok(t, owner, "GET", "/me/verification", nil, &st)
	if !st.Verified {
		t.Error("the real owner could not be verified")
	}
	if s, c := e.call(t, impostor, "GET", "/me/profile", nil, nil); s != 403 || c != auth.CodeAccountNotActive {
		t.Errorf("the impostor can still use the app: %d %s", s, c)
	}
}

func TestBans(t *testing.T) {
	e := newEnv(t)
	p := e.verified(t, e.withProfile(t, "amaya"), amayaIC)
	other := e.withProfile(t, "other")
	a, b := e.one(t, `SELECT id::text FROM profiles WHERE handle = 'amaya.lens'`), e.one(t, `SELECT id::text FROM profiles WHERE handle = 'other.lens'`)
	e.exec(t, `WITH i AS (INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'accepted') RETURNING id)
		INSERT INTO matches (profile_a_id, profile_b_id, interest_id) SELECT LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), id FROM i`, a, b)
	path := "/accounts/" + p.account
	status := func(form url.Values, want int, text string) {
		t.Helper()
		e.post(t, path+"/status", form, want, text)
	}
	banned := func() string { t.Helper(); return e.one(t, `SELECT count(*)::text FROM banned_identifiers`) }

	status(url.Values{"status": {"banned"}, "reason": {"scam"}}, 422, "ban the ID document")
	status(url.Values{"status": {"banned"}, "reason": {""}, "documents": {"ban"}}, 422, "write why")
	status(url.Values{"status": {"nonsense"}, "reason": {"x"}}, 404, "")
	status(url.Values{"status": {"banned"}, "reason": {"scam"}, "documents": {"ban"}}, 303, "")
	if banned() != "2" {
		t.Errorf("%s identifiers banned, want the login and the IC", banned())
	}
	if r := e.one(t, `SELECT end_reason FROM matches`); r != "ban" {
		t.Errorf("match ended by %q", r)
	}

	// Coming back with a new login and the same IC does not work.
	e.exec(t, `DELETE FROM people WHERE id = $1`, p.id)
	back := e.withProfile(t, "back")
	id := e.submit(t, back, amayaIC)
	if !strings.Contains(e.page(t, "/requests/"+id), "belongs to a banned person") {
		t.Error("the reviewer is not told about the ban")
	}
	form := e.approval(t, id, amayaIC)
	form.Set("confirmed", "on")
	e.post(t, "/requests/"+id+"/approve", form, 422, "banned person")

	// A ban can be lifted.
	path = "/accounts/" + other.account
	before := banned()
	status(url.Values{"status": {"banned"}, "reason": {"mistake"}}, 303, "")
	status(url.Values{"status": {"active"}, "reason": {"was a mistake"}}, 303, "")
	if banned() != before {
		t.Error("lifting a ban left the login banned")
	}
	e.ok(t, other, "GET", "/me/profile", nil, nil)
	if body := e.page(t, path); !strings.Contains(body, "account_banned") || !strings.Contains(body, "was a mistake") {
		t.Error("the account page does not show what was done")
	}
}

func TestAccountSearch(t *testing.T) {
	e := newEnv(t)
	p := e.withProfile(t, "amaya")
	e.withProfile(t, "zoe")
	for q, found := range map[string]bool{"": true, "@amaya": true, "amaya.lens": true, "lens": false, "AMAYA@example.com": true, "perera": true, p.account: true, "zoe": false, "%": false, "'": false} {
		if got := strings.Contains(e.page(t, "/accounts?q="+url.QueryEscape(q)), "/accounts/"+p.account); got != found {
			t.Errorf("search %q found = %v, want %v", q, got, found)
		}
	}
	e.exec(t, `UPDATE profiles SET first_name = '<script>alert(1)</script>' WHERE handle = 'amaya.lens'`)
	if strings.Contains(e.page(t, "/accounts/"+p.account), "<script>") {
		t.Error("a name can put code into the page")
	}
	e.exec(t, `INSERT INTO posts (profile_id, caption) SELECT id, 'my trip' FROM profiles WHERE handle = 'amaya.lens'`)
	post := e.one(t, `SELECT id::text FROM posts`)
	if !strings.Contains(e.page(t, "/posts"), "my trip") || !strings.Contains(e.page(t, "/posts?account="+p.account), "my trip") {
		t.Error("the post is not on the posts page")
	}
	e.post(t, "/posts/"+post, url.Values{"decision": {"hide"}}, 303, "")
	if !strings.Contains(e.page(t, "/posts"), "Show again") {
		t.Error("the post was not hidden")
	}
	e.exec(t, `INSERT INTO reports (reporter_account_id, profile_id, post_id, reason, details) SELECT $1, profile_id, id, 'scam', 'asked for money' FROM posts`, p.account)
	report := e.one(t, `SELECT id::text FROM reports`)
	if !strings.Contains(e.page(t, "/"), "1 open reports") || !strings.Contains(e.page(t, "/reports"), "asked for money") {
		t.Error("the report is not shown")
	}
	e.post(t, "/reports/"+report, url.Values{"decision": {"maybe"}}, 404, "")
	e.post(t, "/reports/"+report, url.Values{"decision": {"actioned"}}, 303, "")
	if !strings.Contains(e.page(t, "/reports"), "No open reports") {
		t.Error("the report is still open")
	}
	for _, path := range []string{"/accounts/nope", "/accounts/00000000-0000-0000-0000-000000000000", "/requests/x", "/other"} {
		if status, _, _ := e.visit(t, "GET", path, nil); status != 404 {
			t.Errorf("%s: %d", path, status)
		}
	}
}

func TestWithoutSignInOnlyThisComputer(t *testing.T) {
	e := newEnv(t)
	for why, edit := range map[string]func(*http.Request){
		"another computer":      func(r *http.Request) { r.RemoteAddr = "192.168.1.5:1" },
		"a disguised website":   func(r *http.Request) { r.Host = "evil.example" },
		"a form on another one": func(r *http.Request) { r.Method = "POST"; r.Header.Set("Sec-Fetch-Site", "cross-site") },
		"an older browser":      func(r *http.Request) { r.Method = "POST"; r.Header.Set("Origin", "https://evil.example") },
	} {
		if status, _, _ := e.visit(t, "GET", "/", nil, edit); status != 403 {
			t.Errorf("%s: %d, want 403", why, status)
		}
	}
	_, _, h := e.visit(t, "GET", "/", nil)
	if csp := h.Get("Content-Security-Policy"); !strings.Contains(csp, "default-src 'none'") || !strings.Contains(csp, "http://localhost:9000") {
		t.Errorf("policy: %s", csp)
	}
}

func TestCloudflareAccess(t *testing.T) {
	e := newEnv(t)
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	other, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/cdn-cgi/access/certs", func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(jose.JSONWebKeySet{Keys: []jose.JSONWebKey{{Key: &key.PublicKey, KeyID: "k", Algorithm: "RS256", Use: "sig"}}})
	})
	access := httptest.NewServer(mux)
	defer access.Close()

	if _, err := admin.New(e.deps, admin.Config{AccessURL: access.URL, AccessAudience: "aud"}); err == nil {
		t.Error("started without a list of admins")
	}
	if e.site, err = admin.New(e.deps, admin.Config{AccessURL: access.URL, AccessAudience: "aud", Emails: []string{"Owner@example.com"}}); err != nil {
		t.Fatal(err)
	}
	token := func(k *rsa.PrivateKey, issuer, audience, email string, expires time.Duration) string {
		t.Helper()
		signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: jose.JSONWebKey{Key: k, KeyID: "k"}}, nil)
		if err != nil {
			t.Fatal(err)
		}
		raw, err := jwt.Signed(signer).Claims(map[string]any{"iss": issuer, "aud": []string{audience}, "email": email,
			"iat": time.Now().Add(-time.Hour).Unix(), "exp": time.Now().Add(expires).Unix()}).Serialize()
		if err != nil {
			t.Fatal(err)
		}
		return raw
	}
	for why, tc := range map[string]struct {
		token string
		want  int
	}{
		"the owner":        {token(key, access.URL, "aud", "owner@example.com", time.Hour), 200},
		"nobody":           {"", 403},
		"someone else":     {token(key, access.URL, "aud", "other@example.com", time.Hour), 403},
		"no email":         {token(key, access.URL, "aud", "", time.Hour), 403},
		"another site":     {token(key, access.URL, "else", "owner@example.com", time.Hour), 403},
		"another team":     {token(key, "https://x.example", "aud", "owner@example.com", time.Hour), 403},
		"an expired token": {token(key, access.URL, "aud", "owner@example.com", -time.Minute), 403},
		"a forged token":   {token(other, access.URL, "aud", "owner@example.com", time.Hour), 403},
	} {
		status, body, _ := e.visit(t, "GET", "/", nil, func(r *http.Request) {
			r.RemoteAddr = "10.0.0.1:1"
			r.Host = "admin.example.com"
			r.Header.Set("Cf-Access-Jwt-Assertion", tc.token)
		})
		if status != tc.want || (tc.want == 200) != strings.Contains(body, "owner@example.com") {
			t.Errorf("%s: %d, want %d", why, status, tc.want)
		}
	}
}
