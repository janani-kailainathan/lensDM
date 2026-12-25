package plans

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log/slog"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-jose/go-jose/v4"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
)

var ctx = context.Background()

const bundle = "com.lensdm.app.test"

// fakeApple signs like the App Store, with its own root certificate.
type fakeApple struct {
	root  *x509.Certificate
	chain []string
	key   *ecdsa.PrivateKey
}

func newFakeApple(t testing.TB, leafExt, middleExt asn1.ObjectIdentifier) *fakeApple {
	t.Helper()
	made := 0
	cert := func(parent *x509.Certificate, signer *ecdsa.PrivateKey, ca bool, mark asn1.ObjectIdentifier) (*x509.Certificate, *ecdsa.PrivateKey) {
		key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		made++
		c := &x509.Certificate{SerialNumber: big.NewInt(int64(made)), Subject: pkix.Name{CommonName: string(rune('a' + made))},
			NotBefore: time.Now().AddDate(-1, 0, 0), NotAfter: time.Now().AddDate(1, 0, 0), IsCA: ca, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageDigitalSignature}
		if ca {
			c.KeyUsage = x509.KeyUsageCertSign
		}
		if mark != nil {
			c.ExtraExtensions = []pkix.Extension{{Id: mark, Value: asn1.NullBytes}}
		}
		if parent == nil {
			parent, signer = c, key
		}
		der, err := x509.CreateCertificate(rand.Reader, c, parent, &key.PublicKey, signer)
		if err != nil {
			t.Fatal(err)
		}
		out, err := x509.ParseCertificate(der)
		if err != nil {
			t.Fatal(err)
		}
		return out, key
	}
	root, rootKey := cert(nil, nil, true, nil)
	middle, middleKey := cert(root, rootKey, true, middleExt)
	leaf, leafKey := cert(middle, middleKey, false, leafExt)
	f := &fakeApple{root: root, key: leafKey}
	for _, c := range []*x509.Certificate{leaf, middle, root} {
		f.chain = append(f.chain, base64.StdEncoding.EncodeToString(c.Raw))
	}
	return f
}

func (f *fakeApple) pool() *x509.CertPool {
	p := x509.NewCertPool()
	p.AddCert(f.root)
	return p
}

func (f *fakeApple) sign(t testing.TB, payload any) string {
	t.Helper()
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.ES256, Key: f.key}, (&jose.SignerOptions{}).WithHeader("x5c", f.chain))
	if err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(payload)
	if err != nil {
		t.Fatal(err)
	}
	sig, err := signer.Sign(raw)
	if err != nil {
		t.Fatal(err)
	}
	out, err := sig.CompactSerialize()
	if err != nil {
		t.Fatal(err)
	}
	return out
}

type env struct {
	*fakeApple
	pool *pgxpool.Pool
	svc  *Service
	api  http.Handler
}

func newEnv(t *testing.T) *env {
	t.Helper()
	apple := newFakeApple(t, leafMark, intermediateMark)
	pool := dbtest.New(t)
	quiet := slog.New(slog.DiscardHandler)
	authSvc, err := auth.New(pool, quiet, nil, nil, auth.Config{})
	if err != nil {
		t.Fatal(err)
	}
	e := &env{fakeApple: apple, pool: pool, svc: New(pool, quiet, []string{bundle}, apple.pool())}
	r := chi.NewRouter()
	e.svc.Webhooks(r)
	r.Group(func(g chi.Router) {
		g.Use(authSvc.RequireSession, auth.RequireActive)
		e.svc.Routes(g)
		g.With(Require).Get("/paid", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) })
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

type person struct{ token, account string }

// person has no free month left.
func (e *env) person(t *testing.T, name string) person {
	t.Helper()
	p := person{token: "token-" + name}
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id)
		INSERT INTO accounts (person_id, trial_ends_at) SELECT id, NOW() - INTERVAL '1 day' FROM p RETURNING id::text`).Scan(&p.account); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(p.token))
	e.exec(t, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, p.account, sum[:])
	return p
}

func (e *env) call(t *testing.T, p person, method, path string, body, out any) (int, httpx.Code) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	if p.token != "" {
		req.Header.Set("Authorization", "Bearer "+p.token)
	}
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

func ms(t time.Time) millis { return millis(t.UnixMilli()) }

// payment is a valid monthly payment, paid now.
func payment(p person) transaction {
	now := time.Now()
	return transaction{ID: "t1", OriginalID: "o1", AccountID: p.account, BundleID: bundle, ProductID: bundle + ".basic.monthly",
		Type: "Auto-Renewable Subscription", Ownership: "PURCHASED", Environment: "Production", Expires: ms(now.AddDate(0, 1, 0)), Signed: ms(now), Price: 290, Currency: "USD"}
}

func (e *env) submit(t *testing.T, p person, x transaction) (int, httpx.Code) {
	t.Helper()
	return e.call(t, p, "POST", "/me/plan/apple", ApplePurchase{e.sign(t, x)}, nil)
}

func (e *env) notify(t *testing.T, kind string, x transaction, r *renewal) {
	t.Helper()
	n := notification{Type: kind, ID: uuid.NewString()}
	n.Data.BundleID, n.Data.Transaction = bundle, e.sign(t, x)
	if r != nil {
		n.Data.Renewal = e.sign(t, r)
	}
	body := map[string]string{"signedPayload": e.sign(t, struct {
		notification
		Signed millis `json:"signedDate"`
	}{n, x.Signed})}
	for range 2 { // Apple may send anything twice
		if s, c := e.call(t, person{}, "POST", "/webhooks/apple", body, nil); s != 200 {
			t.Fatalf("%s: %d %s", kind, s, c)
		}
	}
}

func (e *env) plan(t *testing.T, p person) (out Plan) {
	t.Helper()
	if s, c := e.call(t, p, "GET", "/me/plan", nil, &out); s != 200 {
		t.Fatalf("plan: %d %s", s, c)
	}
	// The plan people see and the one that opens the app must always agree.
	if s, _ := e.call(t, p, "GET", "/paid", nil, nil); (s == 204) != out.Active || (!out.Active && s != 402) {
		t.Errorf("plan %+v, but the app answers %d", out, s)
	}
	return out
}

func TestTrialThenPlan(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "a")
	if got := e.plan(t, p); got.Active || got.Plan != "none" || got.Until != nil {
		t.Errorf("after the free month: %+v", got)
	}
	if s, c := e.call(t, p, "GET", "/paid", nil, nil); s != 402 || c != CodePlanRequired {
		t.Errorf("%d %s", s, c)
	}
	e.exec(t, `UPDATE accounts SET trial_ends_at = NOW() + INTERVAL '1 day'`)
	if got := e.plan(t, p); got.Plan != "trial" || got.Renews || got.Source != nil {
		t.Errorf("in the free month: %+v", got)
	}
	x := payment(p)
	if s, c := e.submit(t, p, x); s != 200 {
		t.Fatalf("%d %s", s, c)
	}
	got := e.plan(t, p)
	if got.Plan != Basic || !got.Renews || got.Grace || *got.Source != "apple" || !got.Until.Equal(x.Expires.time()) {
		t.Errorf("paid: %+v", got)
	}
	e.exec(t, `UPDATE accounts SET trial_ends_at = NOW() - INTERVAL '1 day'`) // the paid time stays
	if got = e.plan(t, p); got.Plan != Basic {
		t.Errorf("%+v", got)
	}
}

func TestSubscriptionLife(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "a")
	now := time.Now()
	at := func(minutes int) millis { return ms(now.Add(time.Duration(minutes) * time.Minute)) }

	// Apple's message comes before the app's.
	first := payment(p)
	first.Expires, first.Signed = at(1), at(-100)
	e.notify(t, "SUBSCRIBED", first, &renewal{OriginalID: "o1", AutoRenew: 1, Signed: at(-100)})
	if got := e.plan(t, p); got.Plan != Basic || !got.Renews {
		t.Fatalf("subscribed: %+v", got)
	}
	e.notify(t, "DID_CHANGE_RENEWAL_STATUS", first, &renewal{OriginalID: "o1", Signed: at(-90)})
	if e.plan(t, p).Renews {
		t.Error("cancelled, but still says it renews")
	}
	e.submit(t, p, first) // the app knows nothing about renewing
	if got := e.plan(t, p); got.Renews || !got.Active {
		t.Errorf("the app's copy changed it: %+v", got)
	}

	// The payment fails, with extra time.
	late := first
	late.Expires, late.Signed = at(-10), at(-9)
	e.exec(t, `UPDATE subscriptions SET expires_at = NOW() - INTERVAL '10 minutes'`)
	if e.plan(t, p).Active {
		t.Error("active after the end")
	}
	e.notify(t, "DID_FAIL_TO_RENEW", late, &renewal{OriginalID: "o1", AutoRenew: 1, GraceUntil: at(600), Signed: at(-9)})
	if got := e.plan(t, p); !got.Grace || !got.Until.Equal(at(600).time()) {
		t.Errorf("grace: %+v", got)
	}

	// It is paid after all, with the better plan.
	second := first
	second.ID, second.ProductID, second.Expires, second.Signed = "t2", bundle+".plus.monthly", at(43000), at(-5)
	e.notify(t, "DID_RENEW", second, &renewal{OriginalID: "o1", AutoRenew: 1, Signed: at(-5)})
	if got := e.plan(t, p); got.Plan != Plus || got.Grace {
		t.Errorf("renewed: %+v", got)
	}

	// Old news changes nothing.
	old := first
	old.Revoked, old.Signed = at(-4), at(-4)
	e.notify(t, "REFUND", old, nil)
	replaced := second
	replaced.ID, replaced.Upgraded, replaced.Expires = "t9", true, at(90000)
	e.notify(t, "DID_CHANGE_RENEWAL_PREF", replaced, nil)
	if got := e.plan(t, p); got.Plan != Plus || !got.Until.Equal(second.Expires.time()) {
		t.Errorf("after old news: %+v", got)
	}

	// Refunded: ends now, and sending the old receipt again does not help.
	refunded := second
	refunded.Revoked, refunded.Signed = at(-3), at(-3)
	e.notify(t, "REFUND", refunded, nil)
	if got := e.plan(t, p); got.Active {
		t.Errorf("refunded: %+v", got)
	}
	e.submit(t, p, second)
	if e.plan(t, p).Active {
		t.Error("an old receipt undid the refund")
	}
	back := second
	back.Signed = at(-2)
	e.notify(t, "REFUND_REVERSED", back, nil)
	if !e.plan(t, p).Active {
		t.Error("the reversed refund did not give the plan back")
	}
	var events, stored int
	if err := e.pool.QueryRow(ctx, `SELECT count(*), count(*) FILTER (WHERE payload::text LIKE '%' || $1 || '%') FROM payment_events`, p.account).Scan(&events, &stored); err != nil || events != 8 || stored != 0 {
		t.Errorf("%d events, %d name the account, %v", events, stored, err)
	}
}

func TestWhoOwnsAPurchase(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "a"), e.person(t, "b")
	x := payment(a)
	if s, c := e.submit(t, b, x); s != 409 || c != CodePurchaseInUse {
		t.Errorf("someone else's purchase: %d %s", s, c)
	}
	anonymous := x
	anonymous.AccountID = ""
	e.notify(t, "SUBSCRIBED", anonymous, nil) // nobody to give it to yet
	if s, _ := e.submit(t, a, anonymous); s != 200 {
		t.Errorf("first to submit: %d", s)
	}
	if s, c := e.submit(t, b, anonymous); s != 409 || c != CodePurchaseInUse {
		t.Errorf("second account: %d %s", s, c)
	}
	// Deleted the account, came back with a new one, and restores the purchase.
	e.exec(t, `DELETE FROM people WHERE id = (SELECT person_id FROM accounts WHERE id = $1)`, a.account)
	if s, c := e.submit(t, b, x); s != 200 || !e.plan(t, b).Active {
		t.Errorf("restore: %d %s", s, c)
	}
}

func TestSubmittedAtOnce(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "a")
	token := e.sign(t, payment(p))
	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() {
			if err := e.svc.SubmitApple(ctx, p.account, token); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if !e.plan(t, p).Active {
		t.Error("not active")
	}
}

func TestFakePurchasesAreRefused(t *testing.T) {
	e := newEnv(t)
	p := e.person(t, "a")
	good := payment(p)
	change := func(f func(*transaction)) string { x := good; f(&x); return e.sign(t, x) }
	stranger := newFakeApple(t, leafMark, intermediateMark)
	noMark := *newFakeApple(t, nil, intermediateMark)
	noMiddleMark := *newFakeApple(t, leafMark, nil)
	stolenChain := *stranger
	stolenChain.chain = e.chain
	parts := strings.Split(e.sign(t, good), ".")
	other := strings.Split(change(func(x *transaction) { x.Expires = ms(time.Now().AddDate(9, 0, 0)) }), ".")
	for why, token := range map[string]string{
		"nothing": "", "text": "a.b.c",
		"another root":     stranger.sign(t, good),
		"another key":      stolenChain.sign(t, good),
		"changed contents": parts[0] + "." + other[1] + "." + parts[2],
		"another app":      change(func(x *transaction) { x.BundleID = "com.other" }),
		"made by Xcode":    change(func(x *transaction) { x.Environment = "Xcode" }),
		"other product":    change(func(x *transaction) { x.ProductID = "coins" }),
		"not monthly plan": change(func(x *transaction) { x.Type = "Consumable" }),
		"family":           change(func(x *transaction) { x.Ownership = "FAMILY_SHARED" }),
		"no date":          change(func(x *transaction) { x.Signed = 0 }),
		"old certificate":  change(func(x *transaction) { x.Signed = ms(time.Now().AddDate(5, 0, 0)) }),
	} {
		if s, _ := e.call(t, p, "POST", "/me/plan/apple", ApplePurchase{token}, nil); s != 400 {
			t.Errorf("%s: %d, want 400", why, s)
		}
		if s, _ := e.call(t, person{}, "POST", "/webhooks/apple", map[string]string{"signedPayload": token}, nil); s != 400 {
			t.Errorf("webhook, %s: %d, want 400", why, s)
		}
	}
	for why, f := range map[string]*fakeApple{"leaf": &noMark, "intermediate": &noMiddleMark} {
		svc := New(e.pool, slog.New(slog.DiscardHandler), []string{bundle}, f.pool())
		if err := svc.SubmitApple(ctx, p.account, f.sign(t, good)); !errors.Is(err, errForged) {
			t.Errorf("%s certificate without Apple's mark: %v", why, err)
		}
	}
	if e.plan(t, p).Active {
		t.Error("a fake purchase opened the app")
	}
}

// Apple's own certificates, from the tests of its open source library.
func TestRealAppleCertificates(t *testing.T) {
	raw, err := os.ReadFile("testdata/apple_chain.txt")
	if err != nil {
		t.Fatal(err)
	}
	var chain [][]byte
	for _, line := range strings.Fields(string(raw)) {
		der, err := base64.StdEncoding.DecodeString(line)
		if err != nil {
			t.Fatal(err)
		}
		chain = append(chain, der)
	}
	apple := New(nil, nil, nil, nil).roots
	at := time.Date(2025, 11, 1, 0, 0, 0, 0, time.UTC)
	if _, err := checkChain(chain, apple, at); err != nil {
		t.Errorf("Apple's certificates are refused: %v", err)
	}
	if _, err := checkChain(chain, apple, at.AddDate(20, 0, 0)); err == nil {
		t.Error("accepted after they ran out")
	}
	if _, err := checkChain(chain, newFakeApple(t, nil, nil).pool(), at); err == nil {
		t.Error("accepted under another root")
	}
}
