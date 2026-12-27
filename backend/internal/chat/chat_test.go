package chat_test

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/chat"
	"lensdm/internal/connections"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/jobs"
	"lensdm/internal/live"
	"lensdm/internal/matching"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
)

var ctx = context.Background()

const appID = "com.lensdm.app.test"

type notification struct {
	Sound, Level                 string
	Token, Topic, Collapse, Body string
	Badge                        int
	Data                         map[string]any
}

// fakeApple records notifications and answers with status and reason.
type fakeApple struct {
	key    *ecdsa.PrivateKey
	url    string
	mu     sync.Mutex
	got    []notification
	status int
	reason string
}

func newFakeApple(t *testing.T) *fakeApple {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	f := &fakeApple{key: key, status: 200}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		token, err := jwt.ParseSigned(strings.TrimPrefix(r.Header.Get("authorization"), "bearer "), []jose.SignatureAlgorithm{jose.ES256})
		var c jwt.Claims
		if err != nil || token.Claims(key.Public(), &c) != nil || c.Issuer != "TEAM" || token.Headers[0].KeyID != "KEY" || c.IssuedAt == nil {
			t.Errorf("bad provider token: %v %+v", err, c)
		}
		raw, _ := io.ReadAll(r.Body)
		var body struct {
			Aps struct {
				Alert struct{ Body string }
				Badge int
				Sound string
				Level string `json:"interruption-level"`
			}
		}
		n := notification{Token: strings.TrimPrefix(r.URL.Path, "/3/device/"), Topic: r.Header.Get("apns-topic"), Collapse: r.Header.Get("apns-collapse-id")}
		if json.Unmarshal(raw, &body) != nil || json.Unmarshal(raw, &n.Data) != nil || r.Header.Get("apns-push-type") != "alert" {
			t.Errorf("bad notification %s", raw)
		}
		n.Body, n.Badge, n.Sound, n.Level = body.Aps.Alert.Body, body.Aps.Badge, body.Aps.Sound, body.Aps.Level
		f.got = append(f.got, n)
		w.WriteHeader(f.status)
		if f.status != 200 {
			fmt.Fprintf(w, `{"reason":%q}`, f.reason)
		}
	}))
	t.Cleanup(srv.Close)
	f.url = srv.URL
	return f
}

func (f *fakeApple) answer(status int, reason string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.status, f.reason = status, reason
}

func (f *fakeApple) take() []notification {
	f.mu.Lock()
	defer f.mu.Unlock()
	got := f.got
	f.got = nil
	return got
}

type env struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	hub     *live.Hub
	jobs    *jobs.Runner
	apple   *fakeApple
	links   *connections.Service
	srv     *httptest.Server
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
	e := &env{pool: pool, uploads: storage.NewUploads(pool, r2, quiet), hub: live.NewHub(pool, quiet), apple: newFakeApple(t)}
	der, err := x509.MarshalPKCS8PrivateKey(e.apple.key)
	if err != nil {
		t.Fatal(err)
	}
	pusher, err := push.New(pool, quiet, &push.Key{TeamID: "TEAM", KeyID: "KEY", PEM: pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}),
		Production: "http://127.0.0.1:1", Sandbox: e.apple.url}, []string{appID})
	if err != nil {
		t.Fatal(err)
	}
	e.jobs = jobs.NewRunner(pool, quiet, map[string]jobs.Handler{push.Job: pusher.Run})
	profiles := profile.New(pool, e.uploads, engines, quiet)
	e.links = connections.New(pool, e.uploads, profiles, e.hub, pusher, quiet)
	r := chi.NewRouter()
	r.Use(authSvc.RequireSession, auth.RequireActive)
	e.uploads.Routes(r)
	profiles.Routes(r)
	pusher.Routes(r)
	r.Group(func(g chi.Router) {
		g.Use(profiles.RequireProfile)
		e.links.Routes(g)
		chat.New(pool, e.uploads, profiles, e.hub, pusher, quiet).Routes(g)
		e.hub.Routes(g)
	})
	e.srv = httptest.NewServer(r)
	t.Cleanup(func() { e.hub.Close(); e.srv.Close() })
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

func (e *env) runJobs(t *testing.T) []notification {
	t.Helper()
	if err := e.jobs.RunDue(ctx); err != nil {
		t.Fatal(err)
	}
	return e.apple.take()
}

type person struct{ token, account, human, id string }

func (e *env) person(t *testing.T, name string) person {
	t.Helper()
	p := person{token: "token-" + name}
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people (verified_at, legal_name, date_of_birth) VALUES (NOW(), 'x', '1996-10-26') RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text, person_id::text`).Scan(&p.account, &p.human); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(p.token))
	e.exec(t, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, p.account, sum[:])
	var mine profile.Mine
	e.ok(t, p, "PUT", "/me/profile", profile.Input{Handle: strings.ToLower(name) + ".lens", FirstName: name, LastName: "Perera", DateOfBirth: "1996-10-26", Gender: "female"}, &mine)
	p.id = mine.ID
	return p
}

func (e *env) match(t *testing.T, a, b person) (m connections.Match) {
	t.Helper()
	var i connections.Interest
	e.ok(t, a, "POST", "/interests", connections.SendRequest{ProfileID: b.id}, &i)
	e.ok(t, b, "POST", "/interests/"+i.ID+"/accept", nil, &m)
	return m
}

func (e *env) call(t *testing.T, p person, method, path string, body, out any) (int, httpx.Code) {
	t.Helper()
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequest(method, e.srv.URL+path, bytes.NewReader(raw))
	req.Header.Set("Authorization", "Bearer "+p.token)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Error(err)
		return 0, ""
	}
	defer resp.Body.Close()
	answer, _ := io.ReadAll(resp.Body)
	if resp.StatusCode >= 400 {
		var b httpx.ErrorBody
		if err := json.Unmarshal(answer, &b); err != nil {
			t.Errorf("%s %s: %q", method, path, answer)
		}
		return resp.StatusCode, b.Error.Code
	}
	if out != nil {
		if err := json.Unmarshal(answer, out); err != nil {
			t.Errorf("%s %s: %q", method, path, answer)
		}
	}
	return resp.StatusCode, ""
}

func (e *env) ok(t *testing.T, p person, method, path string, body, out any) {
	t.Helper()
	if status, code := e.call(t, p, method, path, body, out); status >= 300 || status == 0 {
		t.Fatalf("%s %s: %d %s", method, path, status, code)
	}
}

func (e *env) wantErr(t *testing.T, p person, method, path string, body any, status int, code httpx.Code) {
	t.Helper()
	if s, c := e.call(t, p, method, path, body, nil); s != status || c != code {
		t.Errorf("%s %s = %d %s, want %d %s", method, path, s, c, status, code)
	}
}

func text(body string) chat.SendInput { return chat.SendInput{ClientID: uuid.NewString(), Body: body} }

func (e *env) say(t *testing.T, p person, conversation, body string) (m chat.Message) {
	t.Helper()
	e.ok(t, p, "POST", "/conversations/"+conversation+"/messages", text(body), &m)
	return m
}

type event struct {
	Type string
	Data map[string]any
}

func (e *env) connect(t *testing.T, p person) *websocket.Conn {
	t.Helper()
	conn, _, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(e.srv.URL, "http")+"/live", http.Header{"Authorization": {"Bearer " + p.token}})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { conn.Close() })
	return conn
}

func next(t *testing.T, c *websocket.Conn, want string) map[string]any {
	t.Helper()
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	var got event
	if err := c.ReadJSON(&got); err != nil {
		t.Fatalf("waiting for %s: %v", want, err)
	}
	if got.Type != want {
		t.Fatalf("got event %+v, want %s", got, want)
	}
	return got.Data
}

func closed(t *testing.T, c *websocket.Conn) {
	t.Helper()
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	if _, _, err := c.ReadMessage(); !websocket.IsCloseError(err, websocket.CloseGoingAway) {
		t.Errorf("connection still open: %v", err)
	}
}

func TestLiveChat(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "Amaya"), e.person(t, "Ruwan")
	phoneA, tabletA, phoneB := e.connect(t, a), e.connect(t, a), e.connect(t, b)

	m := e.match(t, a, b)
	next(t, phoneB, "interest")
	conv := m.ConversationID
	for _, c := range []*websocket.Conn{phoneA, tabletA, phoneB} {
		if d := next(t, c, "match"); d["conversation_id"] != conv {
			t.Errorf("match event %v", d)
		}
	}
	sent := e.say(t, a, conv, "  hello  ")
	if sent.Body != "hello" || sent.Type != "text" || sent.SenderID != a.id || sent.PhotoURL != nil {
		t.Errorf("sent %+v", sent)
	}
	for _, c := range []*websocket.Conn{phoneA, tabletA, phoneB} { // my other devices see it too
		if d := next(t, c, "message"); d["id"] != sent.ID || d["body"] != "hello" || d["client_id"] != sent.ClientID {
			t.Errorf("message event %v", d)
		}
	}
	if err := phoneB.WriteJSON(live.Incoming{Type: "typing", ConversationID: conv}); err != nil {
		t.Fatal(err)
	}
	if d := next(t, phoneA, "typing"); d["profile_id"] != b.id {
		t.Errorf("typing event %v", d)
	}
	next(t, tabletA, "typing")

	e.ok(t, b, "PUT", "/messages/"+sent.ID+"/like", nil, nil)
	e.ok(t, b, "PUT", "/messages/"+sent.ID+"/like", nil, nil) // no second event
	e.ok(t, b, "PUT", "/conversations/"+conv+"/read", chat.ReadRequest{MessageID: sent.ID}, nil)
	next(t, phoneA, "like")
	if d := next(t, phoneA, "read"); d["profile_id"] != b.id {
		t.Errorf("read event %v", d)
	}
	e.ok(t, b, "DELETE", "/matches/"+m.ID, nil, nil)
	next(t, phoneA, "match_ended")

	// Signed out: disconnected at the next check. The other device stays.
	e.exec(t, `DELETE FROM sessions WHERE account_id = $1`, b.account)
	if err := e.hub.Recheck(ctx); err != nil {
		t.Fatal(err)
	}
	next(t, phoneB, "like")
	next(t, phoneB, "read")
	next(t, phoneB, "match_ended")
	closed(t, phoneB)
	e.hub.Close()
	closed(t, phoneA)
}

func TestLastActive(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya"), e.person(t, "ruwan")
	m := e.match(t, a, b)
	active := func() *time.Time {
		t.Helper()
		var c chat.Conversation
		e.ok(t, a, "GET", "/conversations/"+m.ConversationID, nil, &c)
		return c.ActiveAt
	}
	if active() != nil {
		t.Error("active before opening the app")
	}
	conn := e.connect(t, b)
	for i := 0; active() == nil && i < 100; i++ {
		time.Sleep(20 * time.Millisecond)
	}
	e.exec(t, `UPDATE profiles SET last_active_at = NOW() - INTERVAL '1 hour' WHERE id = $1`, b.id)
	if at := active(); at == nil || time.Since(*at) > time.Minute {
		t.Errorf("while the app is open: %v", at)
	}
	_ = conn.Close()
	for i := 0; e.hub.Online(b.id) && i < 100; i++ {
		time.Sleep(20 * time.Millisecond)
	}
	time.Sleep(200 * time.Millisecond) // saves the time after leaving
	e.exec(t, `UPDATE profiles SET last_active_at = NOW() - INTERVAL '1 hour' WHERE id = $1`, b.id)
	if at := active(); at == nil || time.Since(*at) < 59*time.Minute {
		t.Errorf("after leaving: %v", at)
	}
	// Whoever hides it doesn't see others' either.
	for _, p := range []person{a, b} {
		e.exec(t, `UPDATE settings SET show_activity = (profile_id <> $1)`, p.id)
		if active() != nil {
			t.Error("shown although one of them hides it")
		}
	}
}

func TestLiveNeedsSignIn(t *testing.T) {
	e := newEnv(t)
	a := e.person(t, "Amaya")
	e.wantErr(t, a, "GET", "/live", nil, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, person{token: "x"}, "GET", "/live", nil, 401, auth.CodeUnauthenticated)
	var conns []*websocket.Conn
	for range 6 {
		conns = append(conns, e.connect(t, a))
	}
	closed(t, conns[0]) // at most five; the oldest goes
}

func TestConversations(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.person(t, "Amaya"), e.person(t, "Ruwan"), e.person(t, "Zoe")
	ab, ac := e.match(t, a, b).ConversationID, e.match(t, a, c).ConversationID
	list := func(p person, query string) (out chat.ConversationList) {
		t.Helper()
		e.ok(t, p, "GET", "/conversations"+query, nil, &out)
		return out
	}
	if got := list(a, ""); len(got.Conversations) != 2 || got.Conversations[0].ID != ac || got.Conversations[0].LastMessage != nil {
		t.Fatalf("before any message: %+v", got)
	}
	var last chat.Message
	for i := range 3 {
		last = e.say(t, b, ab, fmt.Sprint("m", i))
	}
	got := list(a, "?limit=1")
	first := got.Conversations[0]
	if first.ID != ab || first.Unread != 3 || first.LastMessage == nil || first.LastMessage.Body != "m2" || first.Person.ID != b.id || first.Person.LastName == nil || got.NextCursor == nil {
		t.Fatalf("after three messages: %+v", got)
	}
	if got = list(a, "?limit=1&cursor="+*got.NextCursor); len(got.Conversations) != 1 || got.Conversations[0].ID != ac || got.NextCursor != nil {
		t.Errorf("second page: %+v", got)
	}
	if n := list(b, "").Conversations[0].Unread; n != 0 {
		t.Errorf("my own messages count as unread: %d", n)
	}

	var page chat.MessageList
	e.ok(t, a, "GET", "/conversations/"+ab+"/messages?limit=2", nil, &page)
	if len(page.Messages) != 2 || page.Messages[0].Body != "m2" || page.NextCursor == nil {
		t.Fatalf("first page %+v", page)
	}
	second, cursor := page.Messages[1], *page.NextCursor
	page = chat.MessageList{}
	e.ok(t, a, "GET", "/conversations/"+ab+"/messages?limit=2&cursor="+cursor, nil, &page)
	if len(page.Messages) != 1 || page.Messages[0].Body != "m0" || page.NextCursor != nil {
		t.Errorf("last page %+v", page)
	}

	read := func(id string) {
		t.Helper()
		e.ok(t, a, "PUT", "/conversations/"+ab+"/read", chat.ReadRequest{MessageID: id}, nil)
	}
	read(second.ID)
	var one chat.Conversation
	if e.ok(t, a, "GET", "/conversations/"+ab, nil, &one); one.Unread != 1 {
		t.Errorf("%d unread, want 1", one.Unread)
	}
	read(last.ID)
	read(second.ID) // late: must not go back
	if e.ok(t, a, "GET", "/conversations/"+ab, nil, &one); one.Unread != 0 {
		t.Errorf("%d unread, want 0", one.Unread)
	}
	if e.ok(t, b, "GET", "/conversations/"+ab, nil, &one); one.TheirReadAt == nil || !one.TheirReadAt.Equal(last.CreatedAt) {
		t.Errorf("their_read_at = %v, want %v", one.TheirReadAt, last.CreatedAt)
	}

	e.wantErr(t, b, "PUT", "/messages/"+last.ID+"/like", nil, 400, httpx.CodeInvalidRequest)
	e.ok(t, a, "PUT", "/messages/"+last.ID+"/like", nil, nil)
	var m chat.Message
	if e.ok(t, b, "GET", "/messages/"+last.ID, nil, &m); !m.Liked {
		t.Error("the heart is missing")
	}
	e.ok(t, a, "DELETE", "/messages/"+last.ID+"/like", nil, nil)
	if e.ok(t, b, "GET", "/messages/"+last.ID, nil, &m); m.Liked {
		t.Error("the heart is still there")
	}

	// Nobody else can see or touch any of it.
	for _, x := range []struct {
		method, path string
		body         any
	}{
		{"GET", "/conversations/" + ab, nil}, {"GET", "/conversations/" + ab + "/messages", nil}, {"POST", "/conversations/" + ab + "/messages", text("x")},
		{"PUT", "/conversations/" + ab + "/read", chat.ReadRequest{MessageID: last.ID}}, {"GET", "/messages/" + last.ID, nil}, {"PUT", "/messages/" + last.ID + "/like", nil},
	} {
		e.wantErr(t, c, x.method, x.path, x.body, 404, httpx.CodeNotFound)
	}
	e.wantErr(t, a, "PUT", "/conversations/"+ac+"/read", chat.ReadRequest{MessageID: last.ID}, 404, httpx.CodeNotFound)
}

func TestSendingRules(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "Amaya"), e.person(t, "Ruwan")
	path := "/conversations/" + e.match(t, a, b).ConversationID + "/messages"
	for why, in := range map[string]chat.SendInput{
		"empty": text("  "), "long": text(strings.Repeat("x", 4001)), "no client ID": {Body: "x"}, "zero byte": text("a\x00b"),
	} {
		if s, _ := e.call(t, a, "POST", path, in, nil); s != 400 {
			t.Errorf("%s: %d, want 400", why, s)
		}
	}
	e.ok(t, a, "POST", path, text(strings.Repeat("අ", 4000)), nil)

	e.exec(t, `UPDATE people SET verified_at = NULL WHERE id = $1`, a.human)
	e.wantErr(t, a, "POST", path, text("x"), 403, connections.CodeVerificationRequired)
	e.wantErr(t, b, "POST", path, text("x"), 409, chat.CodeChatUnavailable)
	e.ok(t, b, "GET", path, nil, nil) // reading still works
	e.exec(t, `UPDATE people SET verified_at = NOW() WHERE id = $1`, a.human)

	e.exec(t, `UPDATE accounts SET status = 'suspended' WHERE id = $1`, b.account)
	e.wantErr(t, a, "POST", path, text("x"), 404, httpx.CodeNotFound)
	e.exec(t, `UPDATE accounts SET status = 'active' WHERE id = $1`, b.account)

	e.exec(t, `INSERT INTO messages (conversation_id, sender_profile_id, client_id, type, body)
		SELECT conversation_id, sender_profile_id, gen_random_uuid(), 'text', 'x' FROM messages, generate_series(1, 60)`)
	e.wantErr(t, a, "POST", path, text("x"), 429, auth.CodeRateLimited)
	e.ok(t, b, "PUT", "/profiles/"+a.id+"/block", nil, nil)
	e.wantErr(t, a, "POST", path, text("x"), 404, httpx.CodeNotFound)
}

func TestSendingAtOnce(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "Amaya"), e.person(t, "Ruwan")
	conv := e.match(t, a, b).ConversationID
	path := "/conversations/" + conv + "/messages"
	same := text("only once")
	ids := make([]string, 8)
	var wg sync.WaitGroup
	for i := range ids {
		wg.Go(func() {
			var m chat.Message
			e.call(t, a, "POST", path, same, &m)
			ids[i] = m.ID
		})
		wg.Go(func() { e.call(t, a, "POST", path, text("a"), nil) })
		wg.Go(func() { e.call(t, b, "POST", path, text("b"), nil) })
	}
	wg.Wait()
	if slices.Sort(ids); ids[0] == "" || ids[0] != ids[7] {
		t.Errorf("a retry made another message: %v", ids)
	}
	if n := e.count(t, `SELECT count(*) FROM messages`); n != 17 {
		t.Errorf("%d messages, want 17", n)
	}
	if n := e.count(t, `SELECT count(DISTINCT created_at) FROM messages`); n != 17 {
		t.Errorf("only %d different times", n)
	}

	// Ending things while messages arrive must neither fail nor get stuck.
	for i := range 6 {
		wg.Go(func() {
			if s, _ := e.call(t, []person{a, b}[i%2], "POST", path, text("x"), nil); s != 200 && s != 404 && s != 401 {
				t.Errorf("while ending: %d", s)
			}
		})
	}
	wg.Go(func() {
		if s, _ := e.call(t, b, "PUT", "/profiles/"+a.id+"/block", nil, nil); s != 204 {
			t.Errorf("block: %d", s)
		}
	})
	wg.Wait()
}

func TestPhotos(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "Amaya"), e.person(t, "Ruwan")
	path := "/conversations/" + e.match(t, a, b).ConversationID + "/messages"
	upload := func(p storage.Purpose) string {
		t.Helper()
		var up storage.Upload
		body := storagetest.JPEG(300)
		e.ok(t, a, "POST", "/uploads", storage.UploadRequest{Purpose: p, ContentType: "image/jpeg", SizeBytes: 300}, &up)
		if s := storagetest.Put(t, up, body); s != 200 {
			t.Fatalf("upload: %d", s)
		}
		return up.ID
	}
	public := text("x")
	public.UploadID = upload(storage.PostPhoto)
	if s, _ := e.call(t, a, "POST", path, public, nil); s < 400 {
		t.Error("a file of another purpose was accepted")
	}
	in := chat.SendInput{ClientID: uuid.NewString(), UploadID: upload(storage.ChatPhoto)}
	var m, again chat.Message
	e.ok(t, a, "POST", path, in, &m)
	e.ok(t, a, "POST", path, in, &again)
	if m.Type != "photo" || m.PhotoURL == nil || again.ID != m.ID {
		t.Fatalf("photo %+v, retry %+v", m, again)
	}
	get := func(link string) int {
		t.Helper()
		resp, err := http.Get(link)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	if s := get(*m.PhotoURL); s != 200 {
		t.Errorf("signed link: %d", s)
	}
	plain, _, _ := strings.Cut(*m.PhotoURL, "?")
	if s := get(plain); s != 403 {
		t.Errorf("link without a signature: %d, want 403", s)
	}

	// The other person leaves: the sender's photo must not stay behind.
	e.exec(t, `DELETE FROM people WHERE id = $1`, b.human)
	if err := e.uploads.CleanUp(ctx); err != nil {
		t.Fatal(err)
	}
	if n := e.count(t, `SELECT count(*) FROM uploads WHERE bucket = 'chat'`); n != 0 {
		t.Error("the photo is still recorded")
	}
	if s := get(*m.PhotoURL); s != 404 {
		t.Errorf("the photo is still stored: %d", s)
	}
}

func token(c string) string { return strings.Repeat(c, 64) }

func (e *env) device(t *testing.T, p person, tok string) {
	t.Helper()
	e.ok(t, p, "PUT", "/me/device", push.Device{PushToken: tok, AppID: appID, Sandbox: true}, nil)
}

func TestNotifications(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "Amaya"), e.person(t, "Ruwan")
	e.device(t, a, token("a"))
	e.device(t, b, token("B")) // stored in lower case
	e.wantErr(t, a, "PUT", "/me/device", push.Device{PushToken: "zz", AppID: appID}, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, a, "PUT", "/me/device", push.Device{PushToken: token("a"), AppID: "com.other"}, 400, httpx.CodeInvalidRequest)

	var i connections.Interest
	e.ok(t, a, "POST", "/interests", connections.SendRequest{ProfileID: b.id}, &i)
	got := e.runJobs(t)
	if len(got) != 1 || got[0].Token != token("b") || got[0].Topic != appID || got[0].Body != "Amaya sent you an interest request" || got[0].Badge != 1 {
		t.Fatalf("interest: %+v", got)
	}
	var m connections.Match
	e.ok(t, b, "POST", "/interests/"+i.ID+"/accept", nil, &m)
	got = e.runJobs(t)
	if len(got) != 1 || got[0].Token != token("a") || !strings.HasPrefix(got[0].Body, "Ruwan accepted") || got[0].Data["conversation_id"] != m.ConversationID {
		t.Fatalf("match: %+v", got)
	}
	settings := profile.Settings{Language: "ta", VisibleTo: "everyone", NotifyMessages: true, NotifyInterests: true}
	e.ok(t, b, "PUT", "/me/settings", settings, nil)
	say := func() chat.Message { t.Helper(); return e.say(t, a, m.ConversationID, "secret words") }
	say()
	got = e.runJobs(t)
	if len(got) != 1 || got[0].Body != "Amaya இடமிருந்து புதிய செய்தி" || got[0].Collapse != m.ConversationID || got[0].Badge != 1 || strings.Contains(fmt.Sprint(got[0]), "secret") {
		t.Fatalf("message: %+v", got)
	}

	// At night there is no sound: here it is 23 o'clock, or 12.
	for hour, sound := range map[int]string{23: "", 12: "default"} {
		offset := time.Now().UTC().Hour() - hour // Etc/GMT+3 is three hours behind
		if offset > 12 {
			offset -= 24
		} else if offset < -12 {
			offset += 24
		}
		settings.QuietHours, settings.TimeZone = true, fmt.Sprintf("Etc/GMT%+d", offset)
		e.ok(t, b, "PUT", "/me/settings", settings, nil)
		say()
		if got = e.runJobs(t); len(got) != 1 || got[0].Sound != sound || (got[0].Level == "passive") != (sound == "") {
			t.Errorf("at %d: %+v", hour, got)
		}
	}
	settings.QuietHours, settings.TimeZone = false, ""
	e.ok(t, b, "PUT", "/me/settings", settings, nil)

	// No longer needed.
	last := say()
	e.ok(t, b, "PUT", "/conversations/"+m.ConversationID+"/read", chat.ReadRequest{MessageID: last.ID}, nil)
	if got = e.runJobs(t); len(got) != 0 {
		t.Errorf("already read: %+v", got)
	}
	settings.NotifyMessages = false
	e.ok(t, b, "PUT", "/me/settings", settings, nil)
	say()
	if got = e.runJobs(t); len(got) != 0 {
		t.Errorf("switched off: %+v", got)
	}
	settings.NotifyMessages = true
	e.ok(t, b, "PUT", "/me/settings", settings, nil)

	// Apple is down: try again later.
	e.apple.answer(503, "ServiceUnavailable")
	say()
	if got = e.runJobs(t); len(got) != 1 {
		t.Fatalf("while down: %+v", got)
	}
	e.apple.answer(200, "")
	e.exec(t, `UPDATE jobs SET run_at = NOW() WHERE finished_at IS NULL`)
	if got = e.runJobs(t); len(got) != 1 {
		t.Errorf("after coming back: %+v", got)
	}

	// The app was removed: forget the phone.
	e.apple.answer(410, "Unregistered")
	say()
	e.runJobs(t)
	if n := e.count(t, `SELECT count(*) FROM devices`); n != 1 {
		t.Errorf("%d devices, want only the other person's", n)
	}
	if n := e.count(t, `SELECT count(*) FROM jobs WHERE finished_at IS NULL`); n != 0 {
		t.Errorf("%d jobs left", n)
	}

	// The same phone, now signed in as someone else, follows the new person.
	e.apple.answer(200, "")
	e.device(t, b, token("a"))
	e.say(t, b, m.ConversationID, "x")
	if got = e.runJobs(t); len(got) != 0 {
		t.Errorf("the previous person's notification reached this phone: %+v", got)
	}
	e.ok(t, b, "DELETE", "/me/device", nil, nil)
	say()
	if got = e.runJobs(t); len(got) != 0 {
		t.Errorf("after removing the device: %+v", got)
	}
	e.exec(t, `UPDATE jobs SET finished_at = NOW() - INTERVAL '8 days'`)
	if err := e.jobs.DeleteOld(ctx); err != nil || e.count(t, `SELECT count(*) FROM jobs`) != 0 {
		t.Errorf("old jobs stay: %v", err)
	}
}

func TestReportMessage(t *testing.T) {
	e := newEnv(t)
	a, b, c := e.person(t, "Amaya"), e.person(t, "Ruwan"), e.person(t, "Zoe")
	conv := e.match(t, a, b).ConversationID
	bad, mine := e.say(t, a, conv, "send money"), e.say(t, b, conv, "no")
	report := func(p person, about, message string) int {
		t.Helper()
		s, _ := e.call(t, p, "POST", "/reports", connections.ReportInput{ProfileID: about, MessageID: message, Reason: "scam"}, nil)
		return s
	}
	e.ok(t, b, "PUT", "/profiles/"+a.id+"/block", nil, nil) // reporting still works afterwards
	if s := report(b, a.id, bad.ID); s != 204 {
		t.Errorf("report: %d", s)
	}
	if s := report(b, a.id, mine.ID); s != 404 {
		t.Errorf("my own message as theirs: %d", s)
	}
	if s := report(c, a.id, bad.ID); s != 404 {
		t.Errorf("someone outside the chat: %d", s)
	}
	list, err := e.links.OpenReports(ctx)
	if err != nil || len(list) != 1 || list[0].Message != "send money" || list[0].MessageID != bad.ID {
		t.Errorf("open reports: %+v, %v", list, err)
	}
}
