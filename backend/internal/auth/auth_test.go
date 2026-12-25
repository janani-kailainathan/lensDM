package auth

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/jobs"
	"lensdm/internal/secret"
)

const (
	appID    = "com.lensdm.app.dev"
	googleID = "123.apps.googleusercontent.com"
	nonce    = "original-nonce"
)

var (
	ctx   = context.Background()
	quiet = slog.New(slog.DiscardHandler)
)

// fakeProvider plays both Apple and Google.
type fakeProvider struct {
	*httptest.Server
	key      *rsa.PrivateKey
	appleKey *ecdsa.PrivateKey

	mu      sync.Mutex
	codes   map[string]string // code → subject
	revoked []string
	down    bool
}

func newFakeProvider(t *testing.T) *fakeProvider {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	ec, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeProvider{key: key, appleKey: ec, codes: map[string]string{}}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /keys", func(w http.ResponseWriter, _ *http.Request) {
		httpx.WriteJSON(w, 200, jose.JSONWebKeySet{Keys: []jose.JSONWebKey{{Key: key.Public(), KeyID: "k1", Algorithm: "RS256", Use: "sig"}}})
	})
	// Both Apple calls must carry a client secret signed with our key.
	apple := func(h func(w http.ResponseWriter, r *http.Request)) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			f.mu.Lock()
			defer f.mu.Unlock()
			if f.down {
				w.WriteHeader(http.StatusBadGateway)
				return
			}
			tok, err := jwt.ParseSigned(r.FormValue("client_secret"), []jose.SignatureAlgorithm{jose.ES256})
			var c jwt.Claims
			if err == nil {
				err = tok.Claims(ec.Public(), &c)
			}
			if err != nil || c.Issuer != "TEAM" || c.Subject != appID || r.FormValue("client_id") != appID || tok.Headers[0].KeyID != "KEY" {
				t.Errorf("bad client secret: %v %+v", err, c)
			}
			h(w, r)
		}
	}
	mux.HandleFunc("POST /token", apple(func(w http.ResponseWriter, r *http.Request) {
		sub, ok := f.codes[r.FormValue("code")]
		if !ok {
			httpx.WriteJSON(w, 400, map[string]string{"error": "invalid_grant"})
			return
		}
		delete(f.codes, r.FormValue("code")) // one use only
		httpx.WriteJSON(w, 200, appleTokens{RefreshToken: "refresh-" + sub, IDToken: f.token(t, sub, nil)})
	}))
	mux.HandleFunc("POST /revoke", apple(func(_ http.ResponseWriter, r *http.Request) {
		f.revoked = append(f.revoked, r.FormValue("token"))
	}))
	f.Server = httptest.NewServer(mux)
	t.Cleanup(f.Close)
	return f
}

// token makes a valid Apple token for sub; change can break it.
func (f *fakeProvider) token(t *testing.T, sub string, change func(map[string]any)) string {
	return f.sign(t, f.key, sub, change)
}

func (f *fakeProvider) sign(t *testing.T, key *rsa.PrivateKey, sub string, change func(map[string]any)) string {
	t.Helper()
	sum := sha256.Sum256([]byte(nonce))
	claims := map[string]any{
		"iss": f.URL + "/apple", "aud": appID, "sub": sub, "email": sub + "@example.com",
		"nonce": hex.EncodeToString(sum[:]), "iat": time.Now().Unix(), "exp": time.Now().Add(time.Minute).Unix(),
	}
	if change != nil {
		change(claims)
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.RS256, Key: key}, (&jose.SignerOptions{}).WithHeader("kid", "k1"))
	if err != nil {
		t.Fatal(err)
	}
	raw, err := jwt.Signed(signer).Claims(claims).Serialize()
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func (f *fakeProvider) apple(t *testing.T, sub string) Credentials {
	f.mu.Lock()
	defer f.mu.Unlock()
	code := fmt.Sprintf("code-%s-%d", sub, time.Now().UnixNano())
	f.codes[code] = sub
	return Credentials{IDToken: f.token(t, sub, nil), Nonce: nonce, AuthorizationCode: code}
}

func (f *fakeProvider) google(t *testing.T, sub string) Credentials {
	return Credentials{Nonce: nonce, IDToken: f.token(t, sub, func(c map[string]any) {
		c["iss"], c["aud"] = f.URL+"/google", googleID
	})}
}

type env struct {
	*fakeProvider
	pool   *pgxpool.Pool
	svc    *Service
	router http.Handler
}

func newEnv(t *testing.T) *env {
	t.Helper()
	pool := dbtest.New(t)
	f := newFakeProvider(t)
	der, err := x509.MarshalPKCS8PrivateKey(f.appleKey)
	if err != nil {
		t.Fatal(err)
	}
	box, _ := secret.NewBox(bytes.Repeat([]byte{1}, 32))
	hasher, _ := secret.NewHasher(bytes.Repeat([]byte{2}, 32))
	svc, err := New(pool, quiet, box, hasher, Config{
		AppleClientIDs: []string{appID}, GoogleClientIDs: []string{googleID},
		AppleKey: &AppleKey{TeamID: "TEAM", KeyID: "KEY", PEM: pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})},
		Endpoints: Endpoints{
			AppleIssuer: f.URL + "/apple", AppleKeys: f.URL + "/keys", AppleToken: f.URL + "/token", AppleRevoke: f.URL + "/revoke",
			GoogleIssuer: f.URL + "/google", GoogleKeys: f.URL + "/keys",
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	r := chi.NewRouter()
	svc.Routes(r)
	return &env{f, pool, svc, r}
}

func (e *env) call(t *testing.T, method, path, token string, body, out any) (int, httpx.Code) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	rec := httptest.NewRecorder()
	e.router.ServeHTTP(rec, req)
	if rec.Code >= 400 {
		var b httpx.ErrorBody
		if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
			t.Fatalf("%s %s: error body %q", method, path, rec.Body)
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

func (e *env) signIn(t *testing.T, p Provider, c Credentials) SignInResponse {
	t.Helper()
	var out SignInResponse
	if status, code := e.call(t, "POST", "/auth/"+string(p), "", c, &out); status != 200 {
		t.Fatalf("sign in with %s: %d %s", p, status, code)
	}
	return out
}

func (e *env) count(t *testing.T, sql string, args ...any) (n int) {
	t.Helper()
	if err := e.pool.QueryRow(ctx, sql, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func TestSignInCreatesOneAccount(t *testing.T) {
	e := newEnv(t)
	first := e.signIn(t, Apple, e.apple(t, "amaya"))
	if !first.NewAccount || first.Account.Verified || first.Account.Status != "active" {
		t.Errorf("first sign-in = %+v", first)
	}
	again := e.signIn(t, Apple, e.apple(t, "amaya"))
	if again.NewAccount || again.Account.ID != first.Account.ID || again.Token == first.Token {
		t.Errorf("second sign-in = %+v", again)
	}
	var me Account
	if status, _ := e.call(t, "GET", "/me", first.Token, nil, &me); status != 200 || me.ID != first.Account.ID ||
		len(me.LoginMethods) != 1 || *me.LoginMethods[0].Email != "amaya@example.com" {
		t.Errorf("me = %d %+v", status, me)
	}
	if n := e.count(t, `SELECT count(*) FROM sessions WHERE token_hash = $1`, []byte(first.Token)); n != 0 {
		t.Error("the session token is stored unhashed")
	}
	if n := e.count(t, `SELECT count(*) FROM login_methods WHERE position('refresh'::bytea IN encrypted_refresh_token) > 0`); n != 0 {
		t.Error("the Apple refresh token is stored unencrypted")
	}
	// Same ID at a different provider is a different person.
	if other := e.signIn(t, Google, e.google(t, "amaya")); !other.NewAccount {
		t.Error("Google sign-in reached the Apple account")
	}
}

func TestSimultaneousFirstSignIn(t *testing.T) {
	e := newEnv(t)
	var wg sync.WaitGroup
	for range 4 {
		wg.Go(func() {
			if _, err := e.svc.SignIn(ctx, Google, e.google(t, "ruwan")); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if a, p := e.count(t, `SELECT count(*) FROM accounts`), e.count(t, `SELECT count(*) FROM people`); a != 1 || p != 1 {
		t.Errorf("%d accounts, %d people; want 1 each", a, p)
	}
}

func TestBadCredentialsAreRejected(t *testing.T) {
	e := newEnv(t)
	attacker, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	with := func(c Credentials, change func(*Credentials)) Credentials { change(&c); return c }
	claim := func(k string, v any) Credentials {
		return with(e.apple(t, "x"), func(c *Credentials) {
			c.IDToken = e.token(t, "x", func(m map[string]any) { m[k] = v })
		})
	}
	unsigned := "eyJhbGciOiJub25lIn0." + strings.Split(e.token(t, "x", nil), ".")[1] + "."
	for name, tc := range map[string]struct {
		c      Credentials
		status int
	}{
		"other app":         {claim("aud", "com.evil.app"), 401},
		"several audiences": {claim("aud", []string{appID, "com.evil.app"}), 401},
		"other issuer":      {claim("iss", e.URL+"/google"), 401},
		"expired":           {claim("exp", time.Now().Add(-time.Minute).Unix()), 401},
		"no nonce in token": {claim("nonce", ""), 401},
		"wrong nonce":       {with(e.apple(t, "x"), func(c *Credentials) { c.Nonce = "guess" }), 401},
		"forged signature":  {with(e.apple(t, "x"), func(c *Credentials) { c.IDToken = e.sign(t, attacker, "x", nil) }), 401},
		"unsigned":          {with(e.apple(t, "x"), func(c *Credentials) { c.IDToken = unsigned }), 401},
		"garbage":           {with(e.apple(t, "x"), func(c *Credentials) { c.IDToken = "nope" }), 401},
		"unknown code":      {with(e.apple(t, "x"), func(c *Credentials) { c.AuthorizationCode = "nope" }), 401},
		"someone's code":    {with(e.apple(t, "x"), func(c *Credentials) { c.AuthorizationCode = e.apple(t, "y").AuthorizationCode }), 401},
		"no code":           {with(e.apple(t, "x"), func(c *Credentials) { c.AuthorizationCode = "" }), 400},
		"empty":             {Credentials{}, 400},
	} {
		t.Run(name, func(t *testing.T) {
			if status, code := e.call(t, "POST", "/auth/apple", "", tc.c, nil); status != tc.status {
				t.Errorf("got %d %s, want %d", status, code, tc.status)
			}
		})
	}
	if n := e.count(t, `SELECT count(*) FROM people`); n != 0 {
		t.Errorf("%d people created by rejected sign-ins", n)
	}
}

func TestAppleOutage(t *testing.T) {
	e := newEnv(t)
	c := e.apple(t, "x")
	e.down = true
	if status, code := e.call(t, "POST", "/auth/apple", "", c, nil); status != 503 || code != CodeProviderUnavailable {
		t.Errorf("got %d %s", status, code)
	}
}

func TestSessions(t *testing.T) {
	e := newEnv(t)
	a, b := e.signIn(t, Google, e.google(t, "g")), e.signIn(t, Google, e.google(t, "g"))
	for _, token := range []string{"", "wrong", a.Token + "x"} {
		if status, code := e.call(t, "GET", "/me", token, nil, nil); status != 401 || code != CodeUnauthenticated {
			t.Errorf("token %q: %d %s", token, status, code)
		}
	}
	if status, _ := e.call(t, "POST", "/auth/sign-out", a.Token, nil, nil); status != 204 {
		t.Errorf("sign out: %d", status)
	}
	if status, _ := e.call(t, "GET", "/me", a.Token, nil, nil); status != 401 {
		t.Errorf("signed-out token still works: %d", status)
	}
	if status, _ := e.call(t, "GET", "/me", b.Token, nil, nil); status != 200 {
		t.Errorf("other device was signed out too: %d", status)
	}

	// Using a session extends it.
	mustExec(t, e.pool, `UPDATE sessions SET last_used_at = NOW() - INTERVAL '2 days', expires_at = NOW() + INTERVAL '1 day'`)
	e.call(t, "GET", "/me", b.Token, nil, nil)
	if n := e.count(t, `SELECT count(*) FROM sessions WHERE expires_at > NOW() + INTERVAL '89 days'`); n != 1 {
		t.Error("session was not extended")
	}
	mustExec(t, e.pool, `UPDATE sessions SET expires_at = NOW() - INTERVAL '1 second'`)
	if status, _ := e.call(t, "GET", "/me", b.Token, nil, nil); status != 401 {
		t.Errorf("expired session still works: %d", status)
	}
}

func TestAddLoginMethod(t *testing.T) {
	e := newEnv(t)
	mine := e.signIn(t, Apple, e.apple(t, "me"))
	other := e.signIn(t, Google, e.google(t, "other"))

	var acc Account
	for range 2 { // repeating is safe
		if status, code := e.call(t, "POST", "/me/login-methods/google", mine.Token, e.google(t, "my-google"), &acc); status != 200 || len(acc.LoginMethods) != 2 {
			t.Fatalf("add: %d %s %+v", status, code, acc)
		}
	}
	if got := e.signIn(t, Google, e.google(t, "my-google")); got.NewAccount || got.Account.ID != mine.Account.ID {
		t.Errorf("Google sign-in went to %+v", got)
	}
	if status, code := e.call(t, "POST", "/me/login-methods/google", mine.Token, e.google(t, "other"), nil); status != 409 || code != CodeLoginMethodInUse {
		t.Errorf("taking another account's login: %d %s", status, code)
	}
	if status, _ := e.call(t, "GET", "/me", other.Token, nil, nil); status != 200 {
		t.Error("the other account was affected")
	}
}

func TestSuspendedAndBanned(t *testing.T) {
	e := newEnv(t)
	in := e.signIn(t, Google, e.google(t, "g"))
	mustExec(t, e.pool, `UPDATE accounts SET status = 'suspended'`)
	if status, _ := e.call(t, "GET", "/me", in.Token, nil, nil); status != 200 {
		t.Errorf("suspended person cannot see their account: %d", status)
	}
	if status, code := e.call(t, "POST", "/me/login-methods/apple", in.Token, e.apple(t, "a"), nil); status != 403 || code != CodeAccountNotActive {
		t.Errorf("suspended person can use the app: %d %s", status, code)
	}
	if status, _ := e.call(t, "DELETE", "/me", in.Token, nil, nil); status != 204 {
		t.Errorf("suspended person cannot delete: %d", status)
	}
	// A ban outlives the deleted account.
	mustExec(t, e.pool, `INSERT INTO banned_identifiers (type, value_hash, reason) VALUES ('google', $1, 'fake')`, e.svc.hasher.Hash("google", "g"))
	if status, code := e.call(t, "POST", "/auth/google", "", e.google(t, "g"), nil); status != 403 || code != CodeAccountBanned {
		t.Errorf("banned person signed up again: %d %s", status, code)
	}
}

func TestDeleteAccountRevokesAppleAccess(t *testing.T) {
	e := newEnv(t)
	runner := jobs.NewRunner(e.pool, quiet, e.svc.Jobs())
	woken := false
	e.svc.OnEnqueue(func() { woken = true })
	in := e.signIn(t, Apple, e.apple(t, "amaya"))
	keep := e.signIn(t, Apple, e.apple(t, "ruwan"))

	if status, _ := e.call(t, "DELETE", "/me", in.Token, nil, nil); status != 204 || !woken {
		t.Fatalf("delete: %d, woken = %v", status, woken)
	}
	if status, _ := e.call(t, "GET", "/me", in.Token, nil, nil); status != 401 {
		t.Errorf("deleted account still works: %d", status)
	}
	if status, _ := e.call(t, "GET", "/me", keep.Token, nil, nil); status != 200 {
		t.Error("someone else was deleted")
	}

	e.down = true // Apple is down at first: the job must survive
	if err := runner.RunDue(ctx); err != nil {
		t.Fatal(err)
	}
	e.down = false
	mustExec(t, e.pool, `UPDATE jobs SET run_at = NOW()`)
	if err := runner.RunDue(ctx); err != nil {
		t.Fatal(err)
	}
	if len(e.revoked) != 1 || e.revoked[0] != "refresh-amaya" {
		t.Errorf("revoked = %v", e.revoked)
	}
	if again := e.signIn(t, Apple, e.apple(t, "amaya")); !again.NewAccount {
		t.Error("deleted account came back")
	}
}

func TestSignInRateLimit(t *testing.T) {
	e := newEnv(t)
	limited := 0
	for range signInsPerMinute * 3 { // more than one window, in case a minute rolls over
		if status, code := e.call(t, "POST", "/auth/google", "", Credentials{}, nil); status == 429 && code == CodeRateLimited {
			limited++
		}
	}
	if limited == 0 {
		t.Error("sign-in is not rate limited")
	}
}

func TestClientIP(t *testing.T) {
	r := httptest.NewRequest("GET", "/", nil)
	r.RemoteAddr = "10.0.0.1:5000"
	r.Header.Set("CF-Connecting-IP", "203.0.113.7")
	if got := (&Service{}).clientIP(r); got != "10.0.0.1" {
		t.Errorf("trusted a header nobody configured: %s", got)
	}
	if got := (&Service{ipHeader: "CF-Connecting-IP"}).clientIP(r); got != "203.0.113.7" {
		t.Errorf("ignored the proxy header: %s", got)
	}
}

func mustExec(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) {
	t.Helper()
	if _, err := pool.Exec(ctx, sql, args...); err != nil {
		t.Fatal(err)
	}
}

// Deleting an account must not give another free month.
func TestOneFreeMonth(t *testing.T) {
	e := newEnv(t)
	planUntil := func(r SignInResponse) time.Time {
		t.Helper()
		session, err := e.svc.Authenticate(context.Background(), r.Token)
		if err != nil {
			t.Fatal(err)
		}
		return session.PlanUntil
	}
	first := e.signIn(t, Google, e.google(t, "amaya"))
	end := planUntil(first)
	if d := time.Until(end); d < 27*24*time.Hour || d > 32*24*time.Hour {
		t.Fatalf("a new account has %v", d)
	}
	if status, _ := e.call(t, "DELETE", "/me", first.Token, nil, nil); status >= 300 {
		t.Fatalf("delete: %d", status)
	}
	if again := planUntil(e.signIn(t, Google, e.google(t, "amaya"))); !again.Equal(end) {
		t.Errorf("came back: until %v, want the rest of the first month, %v", again, end)
	}
	mustExec(t, e.pool, `UPDATE used_trials SET trial_ends_at = NOW() - INTERVAL '5 days'`)
	other := e.signIn(t, Apple, e.apple(t, "new-login"))
	if planUntil(other).Before(end.Add(-time.Hour)) {
		t.Error("a new person has no free month")
	}
	if n := e.count(t, `SELECT count(*) FROM used_trials WHERE position('amaya'::bytea IN value_hash) > 0`); n != 0 {
		t.Error("the login is stored readable")
	}
}
