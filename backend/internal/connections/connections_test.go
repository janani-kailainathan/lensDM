package connections_test

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"log/slog"
	"maps"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/connections"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/matching"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
)

var ctx = context.Background()

type env struct {
	pool *pgxpool.Pool
	svc  *connections.Service
	api  http.Handler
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
	uploads := storage.NewUploads(pool, r2, quiet)
	profiles := profile.New(pool, uploads, engines, quiet)
	pusher, err := push.New(pool, quiet, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	e := &env{pool: pool, svc: connections.New(pool, uploads, profiles, live.NewHub(pool, quiet), pusher, quiet)}
	r := chi.NewRouter()
	r.Use(authSvc.RequireSession, auth.RequireActive)
	profiles.Routes(r)
	r.Group(func(g chi.Router) {
		g.Use(profiles.RequireProfile)
		posts.New(pool, nil, quiet).Routes(g)
		e.svc.Routes(g)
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

func (e *env) count(t *testing.T, sql string, args ...any) (n int) {
	t.Helper()
	if err := e.pool.QueryRow(ctx, sql, args...).Scan(&n); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
	return n
}

type person struct{ token, account, human, id string }

func (e *env) person(t *testing.T, name, gender string, verified bool) person {
	t.Helper()
	p := person{token: "token-" + name}
	if err := e.pool.QueryRow(ctx, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text, person_id::text`).Scan(&p.account, &p.human); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(p.token))
	e.exec(t, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, p.account, sum[:])
	var mine profile.Mine
	e.ok(t, p, "PUT", "/me/profile", profile.Input{Handle: name + ".lens", FirstName: strings.ToUpper(name), LastName: "Perera", DateOfBirth: "1996-10-26", Gender: gender, City: "Galle"}, &mine)
	p.id = mine.ID
	if verified {
		e.exec(t, `UPDATE people SET verified_at = NOW(), legal_name = 'x', date_of_birth = '1996-10-26' WHERE id = $1`, p.human)
	}
	return p
}

func (e *env) pair(t *testing.T) (a, b person) {
	t.Helper()
	return e.person(t, "amaya", "female", true), e.person(t, "ruwan", "male", true)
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

func to(p person) connections.SendRequest { return connections.SendRequest{ProfileID: p.id} }

func (e *env) send(t *testing.T, from, target person) (out connections.Interest) {
	t.Helper()
	e.ok(t, from, "POST", "/interests", to(target), &out)
	return out
}

func (e *env) match(t *testing.T, a, b person) (out connections.Match) {
	t.Helper()
	e.ok(t, b, "POST", "/interests/"+e.send(t, a, b).ID+"/accept", nil, &out)
	return out
}

func (e *env) received(t *testing.T, p person) []connections.Interest {
	t.Helper()
	var out connections.InterestList
	e.ok(t, p, "GET", "/interests?direction=received", nil, &out)
	return out.Interests
}

func (e *env) matches(t *testing.T, p person) []connections.Match {
	t.Helper()
	var out connections.MatchList
	e.ok(t, p, "GET", "/matches", nil, &out)
	return out.Matches
}

func TestFromInterestToMatchAndBack(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	sent := e.send(t, a, b)
	if sent.Direction != "sent" || sent.Status != "pending" || sent.Person.ID != b.id || sent.Person.Age < 18 || sent.Person.City != "Galle" {
		t.Errorf("sent %+v", sent)
	}
	got := e.received(t, b)
	if len(got) != 1 || got[0].Person.ID != a.id || got[0].Direction != "received" || got[0].Person.LastName != nil {
		t.Fatalf("received %+v", got)
	}
	e.wantErr(t, a, "POST", "/interests", to(b), 409, connections.CodeInterestPending)
	e.wantErr(t, b, "POST", "/interests", to(a), 409, connections.CodeInterestReceived)
	e.wantErr(t, a, "POST", "/interests/"+sent.ID+"/accept", nil, 404, httpx.CodeNotFound) // not theirs to accept
	e.wantErr(t, b, "POST", "/interests/"+sent.ID+"/withdraw", nil, 404, httpx.CodeNotFound)

	var m connections.Match
	e.ok(t, b, "POST", "/interests/"+sent.ID+"/accept", nil, &m)
	if m.ConversationID == "" || m.Person.LastName == nil || *m.Person.LastName != "Perera" {
		t.Errorf("match %+v", m)
	}
	if list := e.matches(t, a); len(list) != 1 || list[0].ID != m.ID || list[0].Person.ID != b.id {
		t.Errorf("the other side sees %+v", list)
	}
	e.wantErr(t, b, "POST", "/interests/"+sent.ID+"/decline", nil, 409, connections.CodeInterestClosed)
	e.wantErr(t, a, "POST", "/interests", to(b), 409, connections.CodeAlreadyMatched)

	stranger := e.person(t, "zoe", "female", true)
	e.wantErr(t, stranger, "DELETE", "/matches/"+m.ID, nil, 404, httpx.CodeNotFound)
	e.ok(t, b, "DELETE", "/matches/"+m.ID, nil, nil)
	e.wantErr(t, b, "DELETE", "/matches/"+m.ID, nil, 404, httpx.CodeNotFound)
	if len(e.matches(t, a)) != 0 || len(e.matches(t, b)) != 0 {
		t.Error("the match is still listed")
	}
	var seen profile.Public
	e.ok(t, a, "GET", "/profiles/"+b.id, nil, &seen)
	if seen.LastName != nil {
		t.Error("the full name is still shown after unmatching")
	}
	// The one who was left waits; the one who left may ask.
	e.wantErr(t, a, "POST", "/interests", to(b), 409, connections.CodeInterestTooSoon)
	e.match(t, b, a)
}

func TestWaitingTimes(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	i := e.send(t, a, b)
	e.ok(t, b, "POST", "/interests/"+i.ID+"/decline", nil, nil)
	e.wantErr(t, a, "POST", "/interests", to(b), 409, connections.CodeInterestTooSoon)
	e.exec(t, `UPDATE interests SET responded_at = NOW() - INTERVAL '31 days'`)
	i = e.send(t, a, b)
	e.ok(t, a, "POST", "/interests/"+i.ID+"/withdraw", nil, nil)
	e.wantErr(t, b, "POST", "/interests/"+i.ID+"/accept", nil, 409, connections.CodeInterestClosed)
	e.wantErr(t, a, "POST", "/interests", to(b), 409, connections.CodeInterestTooSoon)
	for _, x := range e.received(t, b) {
		if x.ID == i.ID {
			t.Error("a withdrawn request is still listed")
		}
	}
	e.exec(t, `UPDATE interests SET responded_at = NOW() - INTERVAL '25 hours' WHERE status = 'withdrawn'`)
	e.send(t, a, b)
}

func TestOnlyVerifiedPeopleMatch(t *testing.T) {
	e := newEnv(t)
	a, b := e.person(t, "amaya", "female", true), e.person(t, "ruwan", "male", false)
	e.wantErr(t, b, "POST", "/interests", to(a), 403, connections.CodeVerificationRequired)
	i := e.send(t, a, b)
	e.wantErr(t, b, "POST", "/interests/"+i.ID+"/accept", nil, 403, connections.CodeVerificationRequired)
	if len(e.received(t, b)) != 1 {
		t.Error("the request was lost")
	}
	e.exec(t, `UPDATE people SET verified_at = NOW(), legal_name = 'x', date_of_birth = '1996-10-26' WHERE id = $1`, b.human)
	e.exec(t, `UPDATE people SET verified_at = NULL WHERE id = $1`, a.human) // the sender lost theirs
	e.wantErr(t, b, "POST", "/interests/"+i.ID+"/accept", nil, 404, httpx.CodeNotFound)
	if e.count(t, `SELECT count(*) FROM matches`) != 0 {
		t.Error("someone matched without verification")
	}
}

func TestSendingRules(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	e.wantErr(t, a, "POST", "/interests", to(a), 400, httpx.CodeInvalidRequest)
	e.wantErr(t, a, "POST", "/interests", connections.SendRequest{ProfileID: "x"}, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, a, "POST", "/interests", connections.SendRequest{ProfileID: "00000000-0000-0000-0000-000000000000"}, 404, httpx.CodeNotFound)
	e.wantErr(t, a, "GET", "/interests?direction=x", nil, 400, httpx.CodeInvalidRequest)

	// Someone hidden can still ask, and is then visible to that person only.
	c := e.person(t, "zoe", "female", true)
	e.ok(t, a, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "matches"}, nil)
	e.wantErr(t, b, "GET", "/profiles/"+a.id, nil, 404, httpx.CodeNotFound)
	i := e.send(t, a, b)
	if len(e.received(t, b)) != 1 {
		t.Error("a request from a hidden person cannot be seen")
	}
	e.ok(t, b, "GET", "/profiles/"+a.id, nil, nil)
	e.wantErr(t, c, "GET", "/profiles/"+a.id, nil, 404, httpx.CodeNotFound)
	e.ok(t, b, "POST", "/interests/"+i.ID+"/decline", nil, nil)
	e.wantErr(t, b, "GET", "/profiles/"+a.id, nil, 404, httpx.CodeNotFound)

	e.exec(t, `INSERT INTO interests (from_profile_id, to_profile_id, status, responded_at) SELECT $1, $2, 'withdrawn', NOW() FROM generate_series(1, 9)`, a.id, b.id)
	e.wantErr(t, a, "POST", "/interests", to(c), 429, posts.CodeDailyLimit)
}

func TestBothActAtOnce(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	together := func(calls ...func() int) []int {
		out := make([]int, len(calls))
		var wg sync.WaitGroup
		for i, f := range calls {
			wg.Go(func() { out[i] = f() })
		}
		wg.Wait()
		return out
	}
	do := func(p person, method, path string, body any) func() int {
		return func() int { s, _ := e.call(t, p, method, path, body, nil); return s }
	}
	for range 8 {
		e.exec(t, `DELETE FROM interests`)
		r := together(do(a, "POST", "/interests", to(b)), do(b, "POST", "/interests", to(a)))
		if r[0]+r[1] != 200+409 {
			t.Fatalf("both asked: %v, want one request", r)
		}
		e.exec(t, `DELETE FROM interests`)
		id := e.send(t, a, b).ID
		r = together(do(b, "POST", "/interests/"+id+"/accept", nil), do(b, "POST", "/interests/"+id+"/accept", nil), do(a, "POST", "/interests/"+id+"/withdraw", nil))
		if r[0]+r[1]+r[2] != 200+409+409 {
			t.Fatalf("accept twice and withdraw: %v, want one winner", r)
		}
		e.exec(t, `DELETE FROM interests`)
		id = e.send(t, a, b).ID
		together(do(b, "POST", "/interests/"+id+"/accept", nil), do(a, "PUT", "/profiles/"+b.id+"/block", nil))
		if n := e.count(t, `SELECT count(*) FROM matches WHERE ended_at IS NULL`); n != 0 {
			t.Fatal("two people are matched although one blocked the other")
		}
		e.exec(t, `DELETE FROM blocks`)
	}
}

func TestBlock(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	c := e.person(t, "zoe", "female", true)
	e.match(t, a, b)
	e.send(t, c, b)
	e.ok(t, a, "PUT", "/profiles/"+b.id+"/follow", nil, nil)
	for range 2 {
		e.ok(t, b, "PUT", "/profiles/"+a.id+"/block", nil, nil)
	}
	e.ok(t, b, "PUT", "/profiles/"+c.id+"/block", nil, nil)
	if len(e.matches(t, a)) != 0 || len(e.received(t, b)) != 0 {
		t.Error("the match or request survived the block")
	}
	if e.count(t, `SELECT count(*) FROM matches WHERE end_reason = 'block'`) != 1 || e.count(t, `SELECT count(*) FROM follows`) != 0 {
		t.Error("the match was not ended by the block, or the follow stayed")
	}
	for _, path := range []string{"/profiles/" + b.id, "/profiles/" + b.id + "/compatibility", "/profiles/" + b.id + "/horoscope"} {
		e.wantErr(t, a, "GET", path, nil, 404, httpx.CodeNotFound)
	}
	e.wantErr(t, a, "POST", "/interests", to(b), 404, httpx.CodeNotFound) // does not reveal the block
	e.wantErr(t, b, "PUT", "/profiles/"+b.id+"/block", nil, 400, httpx.CodeInvalidRequest)
	var list connections.BlockList
	e.ok(t, b, "GET", "/me/blocks", nil, &list)
	if len(list.Blocked) != 2 || list.Blocked[1].ID != a.id {
		t.Errorf("blocked: %+v", list.Blocked)
	}
	e.ok(t, b, "DELETE", "/profiles/"+a.id+"/block", nil, nil)
	e.ok(t, a, "GET", "/profiles/"+b.id, nil, nil)
	if len(e.matches(t, a)) != 0 {
		t.Error("unblocking brought the match back")
	}
}

// The numbers on a profile say how many, and nothing about a decline.
func TestInterestNumbers(t *testing.T) {
	e := newEnv(t)
	her := e.person(t, "her", "female", true)
	a, b, c := e.person(t, "asha", "male", true), e.person(t, "bimal", "male", true), e.person(t, "chandran", "male", true)
	check := func(when string, viewer, of person, in, out, matches int) {
		t.Helper()
		var p profile.Public
		e.ok(t, viewer, "GET", "/profiles/"+of.id, nil, &p)
		if got := [3]int{p.Stats.InterestsIn, p.Stats.InterestsOut, p.Stats.Matches}; got != [3]int{in, out, matches} {
			t.Errorf("%s: got %v, want %v", when, got, [3]int{in, out, matches})
		}
	}
	check("at first", a, her, 0, 0, 0)
	fromA, fromB := e.send(t, a, her).ID, e.send(t, b, her).ID
	e.send(t, her, c)
	check("after three interests", a, her, 2, 1, 0)
	check("the sender", her, a, 0, 1, 0)

	e.ok(t, her, "POST", "/interests/"+fromA+"/decline", nil, nil)
	check("after a decline", a, her, 2, 1, 0)
	check("declined sender", her, a, 0, 1, 0)

	e.ok(t, her, "POST", "/interests/"+fromB+"/accept", nil, nil)
	check("after a match", a, her, 1, 1, 1)
	check("the match", a, b, 0, 0, 1)

	e.ok(t, her, "PUT", "/profiles/"+b.id+"/block", nil, nil)
	check("after a block", a, her, 1, 1, 0)
}

func TestLists(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	m := e.match(t, a, b)
	c := e.person(t, "zoe", "female", true)
	e.match(t, c, b)
	var page connections.MatchList
	e.ok(t, b, "GET", "/matches?limit=1", nil, &page)
	if len(page.Matches) != 1 || page.Matches[0].Person.ID != c.id || page.NextCursor == nil {
		t.Fatalf("first page %+v", page)
	}
	next := page.NextCursor
	page = connections.MatchList{}
	e.ok(t, b, "GET", "/matches?limit=1&cursor="+*next, nil, &page)
	if len(page.Matches) != 1 || page.Matches[0].ID != m.ID || page.NextCursor != nil {
		t.Errorf("second page %+v", page)
	}
	e.exec(t, `UPDATE accounts SET status = 'suspended' WHERE id = $1`, c.account)
	if list := e.matches(t, b); len(list) != 1 {
		t.Error("a suspended person is still listed")
	}
	e.ok(t, a, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone", Paused: true}, nil)
	if list := e.matches(t, b); len(list) != 1 {
		t.Error("a paused person lost their matches")
	}
}

// Scores for a list leave out everyone who can't be compared.
func TestCompatibilityOfMany(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	same, blocked, noBirth := e.person(t, "same", "female", true), e.person(t, "blocked", "male", true), e.person(t, "nobirth", "male", true)
	birth := func(p person) {
		t.Helper()
		e.ok(t, p, "PUT", "/me/horoscope", profile.Birth{NameAtBirth: "Some One", BirthTime: "08:30", Timezone: "Asia/Colombo", Latitude: 6.9, Longitude: 79.8, VisibleTo: "verified"}, nil)
	}
	path := "/compatibility?ids=" + strings.Join([]string{a.id, b.id, same.id, blocked.id, noBirth.id}, ",")
	e.wantErr(t, a, "GET", path, nil, 409, profile.CodeBirthRequired)
	for _, p := range []person{a, b, same, blocked} {
		birth(p)
	}
	e.ok(t, blocked, "PUT", "/profiles/"+a.id+"/block", nil, nil)

	var one matching.MatchReport
	e.ok(t, a, "GET", "/profiles/"+b.id+"/compatibility", nil, &one)
	check := func(why string) {
		t.Helper()
		var got profile.Compatibilities
		e.ok(t, a, "GET", path, nil, &got)
		if len(got.People) != 1 || len(got.People[b.id].Results) != len(one.Results) {
			t.Fatalf("%s: got %d people, %+v", why, len(got.People), got.People[b.id])
		}
		for i, r := range got.People[b.id].Results {
			if r.Engine != one.Results[i].Engine || r.Score != one.Results[i].Score || r.Verdict != one.Results[i].Verdict {
				t.Errorf("%s: %s differs from the score on the profile", why, r.Engine)
			}
			if len(r.Details) > 0 {
				t.Errorf("%s: %s reveals details", why, r.Engine)
			}
		}
	}
	check("fresh charts")
	if _, err := e.pool.Exec(t.Context(), `UPDATE charts SET versions = '{}'`); err != nil {
		t.Fatal(err)
	}
	check("charts of older engines")

	for _, bad := range []string{"", "x", strings.Repeat(b.id+",", 50) + b.id} {
		e.wantErr(t, a, "GET", "/compatibility?ids="+bad, nil, 400, httpx.CodeInvalidRequest)
	}
}

func TestBestFits(t *testing.T) {
	e := newEnv(t)
	a, matched := e.pair(t)
	birth := func(p person, at string) {
		t.Helper()
		e.ok(t, p, "PUT", "/me/horoscope", profile.Birth{NameAtBirth: "Some One", BirthTime: at, Timezone: "Asia/Colombo", Latitude: 6.9, Longitude: 79.8, VisibleTo: "verified"}, nil)
	}
	const path = "/best-fits?engine="
	e.wantErr(t, a, "GET", path+"VEDIC_VAKYA", nil, 409, profile.CodeBirthRequired)
	birth(a, "08:30")
	for _, bad := range []string{"", "TAROT"} {
		e.wantErr(t, a, "GET", path+bad, nil, 400, httpx.CodeInvalidRequest)
	}
	list := func(engine matching.EngineID) []profile.Fit {
		t.Helper()
		var got profile.BestFits
		e.ok(t, a, "GET", path+string(engine), nil, &got)
		return got.People
	}
	if got := list("VEDIC_VAKYA"); got == nil || len(got) != 0 {
		t.Fatalf("got %v, want an empty list", got)
	}

	e.person(t, "nobirth", "male", true)
	woman, old := e.person(t, "woman", "female", true), e.person(t, "old", "male", true)
	declined, blocked, asked := e.person(t, "declined", "male", true), e.person(t, "blocked", "male", true), e.person(t, "asked", "male", true)
	want := map[string]bool{asked.id: true}
	for _, p := range []person{matched, woman, old, declined, blocked, asked} {
		birth(p, "08:30")
	}
	for i := range 8 { // births days apart, for different stars and scores
		p := e.person(t, fmt.Sprintf("man%d", i), "male", i%2 == 0)
		e.exec(t, `UPDATE profiles SET date_of_birth = date_of_birth + $2::int WHERE id = $1`, p.id, i*3)
		birth(p, "17:30")
		want[p.id] = true
	}
	e.exec(t, `UPDATE profiles SET date_of_birth = '1940-01-01' WHERE id = $1`, old.id)
	e.exec(t, `UPDATE partner_preferences SET max_age = 60 WHERE profile_id = $1`, a.id)
	e.exec(t, `INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'declined')`, declined.id, a.id)
	e.exec(t, `INSERT INTO interests (from_profile_id, to_profile_id) VALUES ($1, $2)`, a.id, asked.id)
	e.ok(t, blocked, "PUT", "/profiles/"+a.id+"/block", nil, nil)
	e.exec(t, `WITH i AS (INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'accepted') RETURNING id)
		INSERT INTO matches (profile_a_id, profile_b_id, interest_id) SELECT LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), id FROM i`, matched.id, a.id)

	better := map[string]int{"RECOMMENDED": 3, "ACCEPTABLE": 2, "CONSULT_ASTROLOGER": 1, "NOT_RECOMMENDED": 0}
	for _, engine := range []matching.EngineID{"VEDIC_VAKYA", "VEDIC_THIRUKANITHAM", "WESTERN_SYNASTRY", "NUMEROLOGY"} {
		people := list(engine)
		seen := map[string]bool{}
		var last matching.EngineResult
		different := false
		for i, p := range people {
			seen[p.Person.ID] = true
			if p.Person.LastName != nil {
				t.Errorf("%s: full name of %s before a match", engine, p.Person.Handle)
			}
			for _, r := range p.Compatibility.Results {
				if len(r.Details) > 0 {
					t.Errorf("%s reveals details", r.Engine)
				}
				if r.Engine != engine {
					continue
				}
				if i > 0 {
					if better[r.Verdict] > better[last.Verdict] || (r.Verdict == last.Verdict && r.Score > last.Score) {
						t.Errorf("%s: %s %v comes after %s %v", engine, r.Verdict, r.Score, last.Verdict, last.Score)
					}
					different = different || r.Score != last.Score
				}
				last = r
			}
		}
		if len(people) != len(want) || !maps.Equal(seen, want) {
			t.Errorf("%s: got %d people, want %d", engine, len(people), len(want))
		}
		if !different {
			t.Errorf("%s: all scores are equal, so this doesn't test the order", engine)
		}
	}
}

func TestCompatibilityAndCharts(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	path := "/profiles/" + b.id + "/compatibility"
	birth := func(p person, visible string) {
		t.Helper()
		e.ok(t, p, "PUT", "/me/horoscope", profile.Birth{NameAtBirth: "Some One", BirthTime: "08:30", Timezone: "Asia/Colombo", Latitude: 6.9, Longitude: 79.8, VisibleTo: visible}, nil)
	}
	e.wantErr(t, a, "GET", path, nil, 409, profile.CodeBirthRequired)
	birth(a, "matches")
	e.wantErr(t, a, "GET", path, nil, 409, profile.CodeNoHoroscope)
	birth(b, "matches")
	e.wantErr(t, a, "GET", "/profiles/"+a.id+"/compatibility", nil, 400, httpx.CodeInvalidRequest)

	details := func(p person, target string) bool {
		t.Helper()
		var r matching.MatchReport
		e.ok(t, p, "GET", "/profiles/"+target+"/compatibility", nil, &r)
		if len(r.Results) != 4 {
			t.Fatalf("%d results", len(r.Results))
		}
		n := 0
		for _, x := range r.Results {
			if x.Status != matching.StatusOK {
				t.Errorf("%s: %s", x.Engine, x.Status)
			}
			if strings.HasPrefix(string(x.Engine), "VEDIC") && len(x.Factors) != 10 {
				t.Errorf("%s has %d factors", x.Engine, len(x.Factors))
			}
			if len(x.Details) > 0 {
				n++
			}
		}
		return n == 4
	}
	if details(a, b.id) {
		t.Error("details reveal birth data before a match")
	}
	e.wantErr(t, a, "GET", "/profiles/"+b.id+"/horoscope", nil, 403, profile.CodePrivate)

	birth(b, "verified")
	var h profile.TheirHoroscope
	e.ok(t, a, "GET", "/profiles/"+b.id+"/horoscope", nil, &h)
	if !details(a, b.id) || h.Charts.VedicThiru.NakshatraName == "" {
		t.Error("verified people may see these charts")
	}
	c := e.person(t, "zoe", "female", false)
	e.wantErr(t, c, "GET", "/profiles/"+b.id+"/horoscope", nil, 403, profile.CodePrivate)

	birth(b, "matches")
	e.match(t, a, b)
	if !details(a, b.id) {
		t.Error("a match cannot see the details")
	}
	e.ok(t, a, "GET", "/profiles/"+b.id+"/horoscope", nil, nil)

	e.ok(t, a, "PUT", "/me/partner-preferences", profile.Preferences{Seeking: "groom", MinAge: 18, MaxAge: 40, PreferredEngines: []matching.EngineID{matching.EngineNumerology}}, nil)
	var r matching.MatchReport
	e.ok(t, a, "GET", path, nil, &r)
	if len(r.Results) != 1 || r.Results[0].Engine != matching.EngineNumerology {
		t.Errorf("my chosen systems were ignored: %+v", r.Results)
	}
}

func TestReports(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	fake := e.person(t, "fake", "male", false)
	e.exec(t, `INSERT INTO posts (profile_id, caption) VALUES ($1, 'stolen')`, fake.id)
	var post string
	if err := e.pool.QueryRow(ctx, `SELECT id::text FROM posts`).Scan(&post); err != nil {
		t.Fatal(err)
	}
	report := func(p person, in connections.ReportInput) (int, httpx.Code) {
		return e.call(t, p, "POST", "/reports", in, nil)
	}
	for why, in := range map[string]connections.ReportInput{
		"myself":      {ProfileID: a.id, Reason: "scam"},
		"no reason":   {ProfileID: b.id},
		"long":        {ProfileID: b.id, Reason: "scam", Details: strings.Repeat("x", 1001)},
		"bad post ID": {ProfileID: b.id, Reason: "scam", PostID: "x"},
	} {
		if s, _ := report(a, in); s != 400 {
			t.Errorf("%s: %d, want 400", why, s)
		}
	}
	if s, _ := report(a, connections.ReportInput{ProfileID: b.id, PostID: post, Reason: "scam"}); s != 404 {
		t.Errorf("someone else's post: %d", s)
	}
	e.ok(t, b, "PUT", "/profiles/"+a.id+"/block", nil, nil)
	for range 2 { // still possible after being blocked; the repeat counts once
		if s, c := report(a, connections.ReportInput{ProfileID: b.id, Reason: "harassment"}); s != 204 {
			t.Fatalf("report: %d %s", s, c)
		}
	}
	if s, c := report(b, connections.ReportInput{ProfileID: fake.id, PostID: post, Reason: "impersonation", Details: "my brother"}); s != 204 {
		t.Fatalf("report: %d %s", s, c)
	}
	e.exec(t, `INSERT INTO reports (reporter_account_id, profile_id, reason) VALUES ($1, $2, 'underage')`, a.account, fake.id)
	list, err := e.svc.OpenReports(ctx)
	if err != nil || len(list) != 3 {
		t.Fatalf("%d open reports, %v", len(list), err)
	}
	if list[0].Reason != "underage" || list[1].Reason != "impersonation" || list[1].Caption != "stolen" || list[1].Others != 1 || list[1].ReporterHandle != "ruwan.lens" || list[2].Reason != "harassment" {
		t.Errorf("order or contents: %+v", list)
	}
	for range 2 {
		if err := e.svc.Resolve(ctx, "admin", list[2].ID, false); err != nil {
			t.Fatal(err)
		}
	}
	if n := e.count(t, `SELECT count(*) FROM admin_actions WHERE action = 'report_dismissed'`); n != 1 {
		t.Errorf("%d actions recorded, want 1", n)
	}
	e.exec(t, `DELETE FROM people WHERE id = $1`, b.human) // a report outlives the reporter
	if list, err = e.svc.OpenReports(ctx); err != nil || len(list) != 2 || list[1].ReporterAccountID != "" {
		t.Errorf("after the reporter left: %+v, %v", list, err)
	}
	e.exec(t, `INSERT INTO reports (reporter_account_id, profile_id, reason, status) SELECT $1, $2, 'other', 'dismissed' FROM generate_series(1, 20)`, a.account, fake.id)
	if s, c := report(a, connections.ReportInput{ProfileID: fake.id, PostID: post, Reason: "scam"}); s != 429 || c != posts.CodeDailyLimit {
		t.Errorf("no limit: %d %s", s, c)
	}
}

// Without a plan, only your matches still see you, and nothing is lost.
func TestPlanEnds(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	c := e.person(t, "zoe", "female", true)
	e.match(t, a, b)
	e.send(t, a, c)
	e.exec(t, `UPDATE accounts SET trial_ends_at = NOW() - INTERVAL '1 minute' WHERE id = $1`, a.account)
	e.ok(t, b, "GET", "/profiles/"+a.id, nil, nil)
	if len(e.matches(t, b)) != 1 {
		t.Error("the match is gone")
	}
	e.wantErr(t, c, "GET", "/profiles/"+a.id, nil, 404, httpx.CodeNotFound)
	if len(e.received(t, c)) != 0 {
		t.Error("a request from someone without a plan is shown")
	}
	e.exec(t, `UPDATE accounts SET trial_ends_at = NOW() + INTERVAL '1 day' WHERE id = $1`, a.account)
	if len(e.received(t, c)) != 1 {
		t.Error("the request did not come back")
	}
}
