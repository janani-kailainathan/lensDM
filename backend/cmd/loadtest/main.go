// Command loadtest fills the `local` environment with made-up people and
// measures how it copes with more and more requests. Run it with `make load`.
// It only accepts the local environment, because it erases everyone there.
package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"flag"
	"fmt"
	"io"
	"log"
	"math"
	mrand "math/rand/v2"
	"net"
	"net/http"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/gorilla/websocket"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	database = "postgres://lensdm:lensdm@127.0.0.1:5442/lensdm_local?sslmode=disable"
	host     = "api.localhost:8443"
	pageSize = 20
)

var (
	people  = flag.Int("people", 5000, "made-up people")
	sockets = flag.Int("sockets", 1000, "people with the app open")
	most    = flag.Int("max", 800, "requests per second in the last step")
	stage   = flag.Duration("stage", 8*time.Second, "time for each step")

	insecure = &tls.Config{InsecureSkipVerify: true} // Caddy's own certificate, on this Mac
	secretID = rand.Text()                           // so that nobody else can guess the tokens
)

func dial(ctx context.Context, network, _ string) (net.Conn, error) {
	return (&net.Dialer{}).DialContext(ctx, network, "127.0.0.1:8443")
}

func token(n int) string { return fmt.Sprintf("load-%s-%d", secretID, n) }

type person struct{ token, id, partner, conversation string }

func main() {
	flag.Parse()
	log.SetFlags(0)
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, database)
	if err != nil {
		log.Fatal(err)
	}
	client := &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{
		DialContext: dial, TLSClientConfig: insecure, MaxIdleConnsPerHost: 500, ForceAttemptHTTP2: false}}
	defer func() {
		var err error
		for range 5 { // the last requests may still be running
			if _, err = pool.Exec(ctx, `TRUNCATE people, uploads, jobs CASCADE`); err == nil {
				return
			}
			time.Sleep(time.Second)
		}
		log.Print("cleaning up: ", err)
	}()
	list, err := fill(ctx, pool, client)
	if err != nil {
		log.Print(err)
		return
	}
	var events atomic.Int64
	open := connect(list, &events)
	log.Printf("%d people, %d with the app open", len(list), open)
	log.Printf("%9s %9s %8s %8s %8s %8s  %s", "wanted/s", "done/s", "half", "95%", "99%", "errors", "slowest kind (95%)")
	for rate := 50; rate <= *most; rate *= 2 {
		run(client, list, rate)
	}
	log.Printf("%d live events arrived", events.Load())
}

func fill(ctx context.Context, pool *pgxpool.Pool, client *http.Client) ([]person, error) {
	exec := func(sql string, args ...any) error {
		_, err := pool.Exec(ctx, sql, args...)
		if err != nil {
			return fmt.Errorf("%.60s: %w", sql, err)
		}
		return nil
	}
	if err := exec(`TRUNCATE people, uploads, jobs CASCADE`); err != nil {
		return nil, err
	}
	// IDs are made from numbers, which keeps the SQL short.
	hashes := make([][]byte, *people)
	for i := range hashes {
		sum := sha256.Sum256([]byte(token(i + 1)))
		hashes[i] = sum[:]
	}
	n := *people
	steps := []struct {
		sql  string
		args []any
	}{
		{`INSERT INTO people (id, legal_name, date_of_birth, verified_at) SELECT md5('p' || n)::uuid, 'Load Test', '1995-05-05', NOW() FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO accounts (id, person_id) SELECT md5('a' || n)::uuid, md5('p' || n)::uuid FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO profiles (id, person_id, handle, first_name, last_name, date_of_birth) SELECT md5('r' || n)::uuid, md5('p' || n)::uuid, 'load' || lpad(n::text, 6, '0'), 'Load', 'Test', '1995-05-05' FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO profile_members (account_id, profile_id, role) SELECT md5('a' || n)::uuid, md5('r' || n)::uuid, 'self' FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO settings (profile_id) SELECT md5('r' || n)::uuid FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO profile_details (profile_id, gender, city, job, bio) SELECT md5('r' || n)::uuid, CASE n % 2 WHEN 0 THEN 'male' ELSE 'female' END, 'Kandy', 'Teacher', repeat('About me. ', 20) FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO partner_preferences (profile_id, seeking) SELECT md5('r' || n)::uuid, CASE n % 2 WHEN 0 THEN 'bride' ELSE 'groom' END FROM generate_series(1, $1::int) n`, []any{n}},
		{`INSERT INTO sessions (account_id, token_hash, expires_at) SELECT md5('a' || n)::uuid, h, NOW() + INTERVAL '1 day' FROM unnest($1::bytea[]) WITH ORDINALITY t(h, n)`, []any{hashes}},
		{`INSERT INTO profile_photos (profile_id, object_key, position) SELECT md5('r' || n)::uuid, 'load/' || n || '/' || k, k FROM generate_series(1, $1::int) n, generate_series(0, 2) k`, []any{n}},
		{`INSERT INTO posts (id, profile_id, caption, created_at) SELECT md5('o' || n || k)::uuid, md5('r' || n)::uuid, 'A made-up post', NOW() - random() * INTERVAL '30 days' FROM generate_series(1, $1::int) n, generate_series(1, 4) k`, []any{n}},
		{`INSERT INTO post_media (post_id, position, object_key, width, height) SELECT id, 0, 'load/post/' || id, 1080, 1350 FROM posts`, nil},
		{`INSERT INTO likes (post_id, profile_id) SELECT md5('o' || n || k)::uuid, md5('r' || 1 + (n * 7 + j * 13) % $1::int)::uuid FROM generate_series(1, $1::int) n, generate_series(1, 4) k, generate_series(1, 10) j ON CONFLICT DO NOTHING`, []any{n}},
		{`INSERT INTO follows (follower_profile_id, followed_profile_id) SELECT md5('r' || n)::uuid, md5('r' || 1 + (n + j * 17) % $1::int)::uuid FROM generate_series(1, $1::int) n, generate_series(1, 10) j ON CONFLICT DO NOTHING`, []any{n}},
		// 1 is matched with 2, 3 with 4, and so on; each pair has 50 messages.
		{`INSERT INTO interests (id, from_profile_id, to_profile_id, status, responded_at) SELECT md5('i' || n)::uuid, md5('r' || n)::uuid, md5('r' || n + 1)::uuid, 'accepted', NOW() FROM generate_series(1, $1::int - 1, 2) n`, []any{n}},
		{`INSERT INTO matches (id, interest_id, profile_a_id, profile_b_id) SELECT md5('m' || n)::uuid, md5('i' || n)::uuid, LEAST(md5('r' || n)::uuid, md5('r' || n + 1)::uuid), GREATEST(md5('r' || n)::uuid, md5('r' || n + 1)::uuid) FROM generate_series(1, $1::int - 1, 2) n`, []any{n}},
		{`INSERT INTO conversations (id, match_id) SELECT md5('c' || n)::uuid, md5('m' || n)::uuid FROM generate_series(1, $1::int - 1, 2) n ON CONFLICT DO NOTHING`, []any{n}},
		{`INSERT INTO messages (conversation_id, sender_profile_id, client_id, type, body, created_at) SELECT c.id, md5('r' || n + k % 2)::uuid, gen_random_uuid(), 'text', 'A made-up message', NOW() - k * INTERVAL '1 hour' FROM generate_series(1, $1::int - 1, 2) n JOIN conversations c ON c.match_id = md5('m' || n)::uuid, generate_series(1, 50) k`, []any{n}},
	}
	for _, s := range steps {
		if err := exec(s.sql, s.args...); err != nil {
			return nil, err
		}
	}
	// One real horoscope, copied to everyone.
	birth := `{"name_at_birth":"Load Test","birth_time":"08:30","birth_place":"Kandy","timezone":"Asia/Colombo","latitude":7.29,"longitude":80.63,"visible_to":"matches"}`
	if status, body := call(client, person{token: token(1)}, "PUT", "/v1/me/horoscope", birth); status != 200 {
		return nil, fmt.Errorf("horoscope: %d %s", status, body)
	}
	for _, sql := range []string{
		`INSERT INTO birth_details SELECT p.id, b.name_at_birth, b.birth_time, b.birth_place, b.timezone, b.utc_offset_hint, b.latitude, b.longitude, b.visible_to, b.updated_at FROM birth_details b, profiles p WHERE p.id <> b.profile_id`,
		`INSERT INTO charts SELECT p.id, c.birth_resolved, c.vakya, c.thirukanitham, c.western, c.numerology, c.versions, c.vakya_nakshatra, c.thiru_nakshatra, c.vakya_dosha, c.thiru_dosha, c.computed_at FROM charts c, profiles p WHERE p.id <> c.profile_id`,
		`ANALYZE`,
	} {
		if err := exec(sql); err != nil {
			return nil, err
		}
	}
	rows, err := pool.Query(ctx, `
SELECT n, md5('r' || n)::uuid::text, md5('r' || CASE n % 2 WHEN 1 THEN n + 1 ELSE n - 1 END)::uuid::text, c.id::text
FROM generate_series(1, $1::int) n JOIN conversations c ON c.match_id = md5('m' || n - (n + 1) % 2)::uuid ORDER BY n`, n)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []person
	for rows.Next() {
		var i int
		var p person
		if err := rows.Scan(&i, &p.id, &p.partner, &p.conversation); err != nil {
			return nil, err
		}
		p.token = token(i)
		list = append(list, p)
	}
	return list, rows.Err()
}

func call(client *http.Client, p person, method, path, body string) (int, string) {
	req, err := http.NewRequest(method, "https://"+host+path, strings.NewReader(body))
	if err != nil {
		return 0, err.Error()
	}
	req.Header.Set("Authorization", "Bearer "+p.token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return 0, err.Error()
	}
	defer resp.Body.Close()
	var b bytes.Buffer
	if _, err := io.Copy(&b, resp.Body); err != nil {
		return 0, err.Error()
	}
	return resp.StatusCode, b.String()
}

// connect opens the live connection for the first people and counts events.
func connect(list []person, events *atomic.Int64) int64 {
	var open atomic.Int64
	var wg sync.WaitGroup
	slots := make(chan struct{}, 50)
	d := websocket.Dialer{NetDialContext: dial, TLSClientConfig: insecure, HandshakeTimeout: 20 * time.Second}
	for _, p := range list[:min(*sockets, len(list))] {
		wg.Go(func() {
			slots <- struct{}{}
			defer func() { <-slots }()
			c, _, err := d.Dial("wss://"+host+"/v1/live", http.Header{"Authorization": {"Bearer " + p.token}})
			if err != nil {
				log.Print("live connection: ", err)
				return
			}
			open.Add(1)
			go func() {
				for {
					if _, _, err := c.ReadMessage(); err != nil {
						return
					}
					events.Add(1)
				}
			}()
		})
	}
	wg.Wait()
	return open.Load()
}

type result struct {
	kind string
	took time.Duration
	ok   bool
}

// request does what the app does, as often as people do it.
func request(client *http.Client, list []person) result {
	p := list[mrand.IntN(len(list))]
	other := list[mrand.IntN(len(list))].id
	kind, method, path, body := "", "GET", "", ""
	switch n := mrand.IntN(100); {
	case n < 30:
		kind, path = "feed", fmt.Sprintf("/v1/feed?limit=%d", pageSize)
	case n < 45:
		kind, path = "profile", "/v1/profiles/"+other
	case n < 55:
		kind, path = "someone's posts", "/v1/profiles/"+other+"/posts"
	case n < 65:
		kind, path = "conversations", "/v1/conversations"
	case n < 80:
		kind, path = "messages", "/v1/conversations/"+p.conversation+"/messages"
	case n < 95:
		kind, method, path = "send", "POST", "/v1/conversations/"+p.conversation+"/messages"
		id := make([]byte, 16)
		_, _ = rand.Read(id) // never fails: see crypto/rand
		body = fmt.Sprintf(`{"client_id":"%x-%x-%x-%x-%x","body":"hello"}`, id[:4], id[4:6], id[6:8], id[8:10], id[10:])
	default:
		kind, path = "compatibility", "/v1/profiles/"+p.partner+"/compatibility"
	}
	start := time.Now()
	status, text := call(client, p, method, path, body)
	ok := status >= 200 && status < 300
	if !ok {
		failures.Do(func() { log.Printf("first error: %s: %d %.200s", kind, status, text) })
	}
	return result{kind, time.Since(start), ok}
}

var failures sync.Once

// run starts rate requests every second, whether or not the earlier ones are
// finished, as real people do.
func run(client *http.Client, list []person, rate int) {
	total := int(stage.Seconds() * float64(rate))
	results := make([]result, total)
	var wg sync.WaitGroup
	start := time.Now()
	for i := range total {
		time.Sleep(time.Until(start.Add(time.Duration(i) * time.Second / time.Duration(rate))))
		wg.Go(func() { results[i] = request(client, list) })
	}
	wg.Wait()
	took := time.Since(start)

	var all []time.Duration
	kinds := map[string][]time.Duration{}
	bad := 0
	for _, r := range results {
		all = append(all, r.took)
		kinds[r.kind] = append(kinds[r.kind], r.took)
		if !r.ok {
			bad++
		}
	}
	slowest, worst := "", time.Duration(0)
	for k, v := range kinds {
		if t := at(v, 0.95); t > worst {
			slowest, worst = k, t
		}
	}
	ms := func(d time.Duration) string { return fmt.Sprintf("%.0f ms", float64(d)/1e6) }
	log.Printf("%9d %9.0f %8s %8s %8s %8d  %s %s", rate, float64(total)/took.Seconds(), ms(at(all, 0.5)), ms(at(all, 0.95)), ms(at(all, 0.99)), bad, slowest, ms(worst))
}

// at returns the time that this share of the requests stayed under.
func at(d []time.Duration, share float64) time.Duration {
	slices.Sort(d)
	return d[max(0, int(math.Ceil(share*float64(len(d))))-1)]
}
