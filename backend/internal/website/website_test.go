package website_test

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"fmt"
	"html"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/connections"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/plans"
	"lensdm/internal/secret"
	"lensdm/internal/website"
)

var ctx = context.Background()

const site = "https://lensdm.test"

type env struct {
	pool  *pgxpool.Pool
	web   http.Handler
	links *connections.Service
	key   *rsa.PrivateKey
	url   string // of the fake Apple and Google
	ip    int
}

func newEnv(t *testing.T) *env {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	keys := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		httpx.WriteJSON(w, 200, jose.JSONWebKeySet{Keys: []jose.JSONWebKey{{Key: key.Public(), KeyID: "k1", Algorithm: "RS256", Use: "sig"}}})
	}))
	t.Cleanup(keys.Close)
	e := &env{pool: dbtest.New(t), key: key, url: keys.URL}
	quiet := slog.New(slog.DiscardHandler)
	box, _ := secret.NewBox(bytes.Repeat([]byte{1}, 32))
	hasher, _ := secret.NewHasher(bytes.Repeat([]byte{2}, 32))
	authSvc, err := auth.New(e.pool, quiet, box, hasher, auth.Config{
		AppleClientIDs: []string{"app"}, GoogleClientIDs: []string{"app"}, AppleWebID: "web", GoogleWebID: "web",
		Endpoints: auth.Endpoints{
			AppleIssuer: e.url + "/apple", AppleKeys: e.url, GoogleIssuer: e.url + "/google", GoogleKeys: e.url,
			AppleAuthorize: e.url + "/apple/sign-in", GoogleAuthorize: e.url + "/google/sign-in",
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	e.links = connections.New(e.pool, nil, nil, nil, nil, quiet)
	e.web, err = website.New(
		website.Deps{Logger: quiet, Auth: authSvc, Reports: e.links, Plans: plans.New(e.pool, quiet, nil, nil), Box: box},
		website.Config{URL: site, ClientIPHeader: "X-Test-IP"})
	if err != nil {
		t.Fatal(err)
	}
	return e
}

func (e *env) exec(t *testing.T, sql string, args ...any) {
	t.Helper()
	if _, err := e.pool.Exec(ctx, sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

func (e *env) count(t *testing.T, sql string, args ...any) (n int) {
	t.Helper()
	if err := e.pool.QueryRow(ctx, sql, args...).Scan(&n); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
	return n
}

// account has a profile and an Apple login with the same name.
func (e *env) account(t *testing.T, name string) (id string) {
	t.Helper()
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id),
		pr AS (INSERT INTO profiles (person_id, handle, first_name, last_name, date_of_birth) SELECT id, $1, 'A', 'B', '1996-10-26' FROM p)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text`, name).Scan(&id); err != nil {
		t.Fatal(err)
	}
	e.exec(t, `INSERT INTO login_methods (account_id, type, value) VALUES ($1, 'apple', $2)`, id, name)
	return id
}

// send makes a request, by default from a new address each time.
func (e *env) send(t *testing.T, method, path string, form url.Values, change func(*http.Request)) (*http.Response, string) {
	t.Helper()
	req := httptest.NewRequest(method, site+path, strings.NewReader(form.Encode()))
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	e.ip++
	req.Header.Set("X-Test-IP", fmt.Sprintf("10.0.%d.%d", e.ip/250, e.ip%250))
	if change != nil {
		change(req)
	}
	rec := httptest.NewRecorder()
	e.web.ServeHTTP(rec, req)
	body, _ := io.ReadAll(rec.Body)
	return rec.Result(), html.UnescapeString(string(body))
}

func (e *env) want(t *testing.T, resp *http.Response, body string, status int, text string) {
	t.Helper()
	if resp.StatusCode != status || !strings.Contains(body, text) {
		t.Errorf("got %d %s\nwant %d with %q", resp.StatusCode, body, status, text)
	}
}

func TestPages(t *testing.T) {
	e := newEnv(t)
	for path, text := range map[string]string{
		"/": "Report the profile", "/report?handle=amaya": `value="amaya"`, "/delete-account": "Continue with Google", "/style.css": "--brand",
	} {
		resp, body := e.send(t, "GET", path, nil, nil)
		e.want(t, resp, body, 200, text)
		if !strings.Contains(resp.Header.Get("Content-Security-Policy"), "default-src 'none'") {
			t.Errorf("%s has no security policy", path)
		}
	}
	resp, body := e.send(t, "GET", "/nope", nil, nil)
	e.want(t, resp, body, 404, "Page not found")
	resp, body = e.send(t, "GET", "/report?handle=%22%3E%3Cscript%3E", nil, nil)
	if raw := httptest.NewRecorder(); resp.StatusCode == 200 {
		e.web.ServeHTTP(raw, httptest.NewRequest("GET", site+"/report?handle=%22%3E%3Cscript%3E", nil))
		if strings.Contains(raw.Body.String(), "<script>") {
			t.Error("the page repeats code from its address")
		}
	}
	_ = body
}

func TestSharedLinks(t *testing.T) {
	e := newEnv(t)
	const id = "0b1a7c3e-1111-4222-8333-444455556666"
	for kind, text := range map[string]string{"u": "shared a profile", "p": "shared a post"} {
		resp, body := e.send(t, "GET", "/"+kind+"/"+id, nil, nil)
		e.want(t, resp, body, 200, text)
		e.want(t, resp, body, 200, `href="lensdm://`+kind+`/`+id+`"`)
		if resp.Header.Get("X-Robots-Tag") != "noindex" {
			t.Error("search engines may list shared links")
		}
		resp, body = e.send(t, "GET", "/"+kind+"/%22%3E%3Cscript%3E", nil, nil)
		e.want(t, resp, body, 404, "Page not found")
	}
}

func TestLegalPages(t *testing.T) {
	e := newEnv(t)
	for _, path := range []string{"/privacy", "/terms"} {
		resp, body := e.send(t, "GET", path, nil, nil)
		e.want(t, resp, body, 200, "Draft.")
		e.want(t, resp, body, 200, "[address]")
	}
	web, err := website.New(website.Deps{}, website.Config{Legal: website.Legal{
		Name: "Lens & Co", Address: "1 Main Street", Email: "help@example.com", Place: "Singapore", Date: "1 January 2027"}})
	if err != nil {
		t.Fatal(err)
	}
	e.web = web
	for _, path := range []string{"/privacy", "/terms"} {
		resp, body := e.send(t, "GET", path, nil, nil)
		e.want(t, resp, body, 200, "Lens & Co, 1 Main Street")
		if strings.Contains(body, "Draft.") || strings.Contains(body, "[") {
			t.Errorf("%s is not finished: %s", path, body)
		}
	}
}

func TestReportWithoutAccount(t *testing.T) {
	e := newEnv(t)
	e.account(t, "fake.amaya.lens") // people may leave out the ending
	form := func(change ...string) url.Values {
		f := url.Values{"handle": {" @Fake.Amaya "}, "reason": {"impersonation"}, "details": {"These are my photos"}, "email": {"real@example.com"}}
		for i := 0; i < len(change); i += 2 {
			f.Set(change[i], change[i+1])
		}
		return f
	}
	for text, f := range map[string]url.Values{
		"no profile with this username": form("handle", "someone.else"),
		"Write the username":            form("handle", " @ "),
		"Choose what is wrong":          form("reason", "x"),
		"Tell us more, in at most":      form("details", strings.Repeat("x", 1001)),
		"Check your email":              form("email", "Real <real@example.com>"),
		"characters we cannot read":     form("details", "a\x00b"),
	} {
		resp, body := e.send(t, "POST", "/report", f, nil)
		e.want(t, resp, body, 422, text)
		if f.Get("reason") == "impersonation" && !strings.Contains(body, `value="impersonation" selected`) {
			t.Error("the form forgot what was chosen")
		}
	}
	resp, body := e.send(t, "POST", "/report", form("website", "http://spam"), nil)
	e.want(t, resp, body, 200, "Report received")
	resp, _ = e.send(t, "POST", "/report", form(), func(r *http.Request) { r.Header.Set("Sec-Fetch-Site", "cross-site") })
	if resp.StatusCode != 403 {
		t.Errorf("another website could send the form: %d", resp.StatusCode)
	}
	if n := e.count(t, `SELECT count(*) FROM reports`); n != 0 {
		t.Fatalf("%d reports from robots or mistakes", n)
	}
	for _, f := range []url.Values{form(), form("email", "REAL@example.com")} {
		resp, body = e.send(t, "POST", "/report", f, nil)
		e.want(t, resp, body, 200, "Report received")
	}
	list, err := e.links.OpenReports(ctx)
	if err != nil || len(list) != 1 || list[0].ReporterEmail != "real@example.com" || list[0].Handle != "fake.amaya.lens" || list[0].ReporterAccountID != "" {
		t.Fatalf("%+v %v", list, err)
	}

	limited := false
	for range 11 {
		resp, _ = e.send(t, "POST", "/report", form("handle", "x"), func(r *http.Request) { r.Header.Set("X-Test-IP", "10.9.9.9") })
		limited = limited || resp.StatusCode == 429
	}
	if !limited {
		t.Error("no limit per address")
	}

	if err := e.links.Resolve(ctx, "admin", list[0].ID, true); err != nil {
		t.Fatal(err)
	}
	emails := func() int { return e.count(t, `SELECT count(*) FROM reports WHERE reporter_email IS NOT NULL`) }
	if err := e.links.CleanUp(ctx); err != nil || emails() != 1 {
		t.Errorf("erased too early: %v", err)
	}
	e.exec(t, `UPDATE reports SET resolved_at = NOW() - INTERVAL '31 days'`)
	if err := e.links.CleanUp(ctx); err != nil || emails() != 0 {
		t.Errorf("the email address stays: %v", err)
	}
}

type signIn struct {
	cookie *http.Cookie
	query  url.Values
}

func (e *env) start(t *testing.T, provider string) signIn {
	t.Helper()
	resp, _ := e.send(t, "GET", "/delete-account/"+provider, nil, nil)
	link, err := url.Parse(resp.Header.Get("Location"))
	if err != nil || resp.StatusCode != 303 || !strings.HasPrefix(link.String(), e.url+"/"+provider+"/sign-in?") || len(resp.Cookies()) != 1 {
		t.Fatalf("%d %v %v", resp.StatusCode, link, err)
	}
	c, q := resp.Cookies()[0], link.Query()
	if !c.HttpOnly || !c.Secure || c.SameSite != http.SameSiteNoneMode || strings.Contains(link.String(), c.Value) {
		t.Errorf("cookie %v, link %v", c, link)
	}
	if q.Get("client_id") != "web" || q.Get("redirect_uri") != site+"/delete-account/callback/"+provider || q.Get("response_mode") != "form_post" || !strings.HasSuffix(q.Get("response_type"), "id_token") || (provider == "apple") != strings.HasPrefix(q.Get("response_type"), "code ") {
		t.Errorf("link %v", link)
	}
	return signIn{c, q}
}

// finish does what Apple's or Google's page does.
func (e *env) finish(t *testing.T, s signIn, provider, sub string, change func(claims map[string]any, form url.Values)) (*http.Response, string) {
	t.Helper()
	claims := map[string]any{"iss": e.url + "/" + provider, "aud": "web", "sub": sub, "nonce": s.query.Get("nonce"),
		"iat": time.Now().Unix(), "exp": time.Now().Add(time.Minute).Unix()}
	form := url.Values{"state": {s.query.Get("state")}}
	if change != nil {
		change(claims, form)
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: e.key}, (&jose.SignerOptions{}).WithHeader("kid", "k1"))
	if err != nil {
		t.Fatal(err)
	}
	token, err := jwt.Signed(signer).Claims(claims).Serialize()
	if err != nil {
		t.Fatal(err)
	}
	if !form.Has("id_token") {
		form.Set("id_token", token)
	}
	return e.send(t, "POST", "/delete-account/callback/"+provider, form, func(r *http.Request) {
		r.Header.Set("Sec-Fetch-Site", "cross-site")
		if s.cookie != nil {
			r.AddCookie(s.cookie)
		}
	})
}

var permission = regexp.MustCompile(`name="permission" value="([^"]+)"`)

func TestDeleteAccount(t *testing.T) {
	e := newEnv(t)
	id, other := e.account(t, "amaya"), e.account(t, "ruwan")
	accounts := func() int { return e.count(t, `SELECT count(*) FROM accounts`) }

	resp, body := e.finish(t, e.start(t, "apple"), "apple", "nobody", nil)
	e.want(t, resp, body, 404, "No account found")
	resp, body = e.finish(t, e.start(t, "google"), "google", "amaya", nil) // the same ID at Google is someone else
	e.want(t, resp, body, 404, "No account found")
	if accounts() != 2 {
		t.Fatal("signing in on the website created an account")
	}

	e.exec(t, `INSERT INTO subscriptions (account_id, plan, source, external_id, transaction_id, expires_at, signed_at) VALUES ($1, 'basic', 'apple', 'o', 't', NOW() + INTERVAL '1 month', NOW())`, id)
	resp, body = e.finish(t, e.start(t, "apple"), "apple", "amaya", nil)
	e.want(t, resp, body, 200, "Apple will keep charging you")
	found := permission.FindStringSubmatch(body)
	if found == nil {
		t.Fatal(body)
	}
	form := url.Values{"permission": {found[1]}}
	resp, body = e.send(t, "POST", "/delete-account", form, nil)
	e.want(t, resp, body, 422, "Tick the box")
	form.Set("sure", "yes")
	resp, _ = e.send(t, "POST", "/delete-account", form, func(r *http.Request) { r.Header.Set("Sec-Fetch-Site", "cross-site") })
	if resp.StatusCode != 403 || accounts() != 2 {
		t.Errorf("another website could delete: %d", resp.StatusCode)
	}
	resp, body = e.send(t, "POST", "/delete-account", form, nil)
	e.want(t, resp, body, 200, "Your account is deleted")
	if accounts() != 1 || e.count(t, `SELECT count(*) FROM accounts WHERE id = $1`, other) != 1 {
		t.Error("the wrong account was deleted")
	}

	for why, p := range map[string]string{"empty": "", "text": "abc", "changed": found[1][:len(found[1])-2] + "AA"} {
		resp, body = e.send(t, "POST", "/delete-account", url.Values{"permission": {p}, "sure": {"yes"}}, nil)
		if resp.StatusCode != 400 {
			t.Errorf("%s permission: %d %s", why, resp.StatusCode, body)
		}
	}
}

func TestStolenSignInsAreRefused(t *testing.T) {
	e := newEnv(t)
	e.account(t, "amaya")
	refused := func(why string, s signIn, change func(map[string]any, url.Values)) {
		t.Helper()
		if resp, body := e.finish(t, s, "apple", "amaya", change); resp.StatusCode != 400 || permission.MatchString(body) {
			t.Errorf("%s: %d", why, resp.StatusCode)
		}
	}
	victim := e.start(t, "apple")
	noCookie, swapped := victim, victim
	noCookie.cookie = nil
	swapped.cookie = e.start(t, "apple").cookie
	refused("no cookie", noCookie, nil)
	refused("another browser", swapped, nil)
	refused("cancelled", victim, func(_ map[string]any, f url.Values) { f.Set("id_token", "") })
	refused("not a token", victim, func(_ map[string]any, f url.Values) { f.Set("id_token", "a.b.c") })
	refused("another state", victim, func(_ map[string]any, f url.Values) { f.Set("state", "x") })
	refused("another nonce", victim, func(c map[string]any, _ url.Values) { c["nonce"] = "x" })
	refused("made for the app", victim, func(c map[string]any, _ url.Values) { c["aud"] = "app" })
	refused("made for another site", victim, func(c map[string]any, _ url.Values) { c["aud"] = "evil" })
	refused("too old", victim, func(c map[string]any, _ url.Values) { c["exp"] = time.Now().Add(-time.Hour).Unix() })
	refused("another issuer", victim, func(c map[string]any, _ url.Values) { c["iss"] = "https://evil.example" })
}
