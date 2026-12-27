package export_test

import (
	"context"
	"crypto/sha256"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/database/dbtest"
	"lensdm/internal/export"
	"lensdm/internal/storage"
	"lensdm/internal/storage/storagetest"
)

var ctx = context.Background()

func exec(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) {
	t.Helper()
	if _, err := pool.Exec(ctx, sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

// person adds an account whose every text contains the name.
func person(t *testing.T, pool *pgxpool.Pool, name string) (account, profile string) {
	t.Helper()
	var human string
	if err := pool.QueryRow(ctx, `WITH p AS (INSERT INTO people (legal_name, date_of_birth, verified_at) VALUES ($1, '1996-10-26', NOW()) RETURNING id)
		INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id::text, person_id::text`, name+"-legal").Scan(&account, &human); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256([]byte(name))
	exec(t, pool, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, NOW() + INTERVAL '1 day')`, account, sum[:])
	exec(t, pool, `INSERT INTO login_methods (account_id, type, value, email) VALUES ($1, 'apple', $2, $3)`, account, name+"-login", name+"@example.com")
	if err := pool.QueryRow(ctx, `INSERT INTO profiles (person_id, handle, first_name, last_name, date_of_birth) VALUES ($1, $2, $3, $4, '1996-10-26') RETURNING id::text`,
		human, name, name+"-first", name+"-last").Scan(&profile); err != nil {
		t.Fatal(err)
	}
	exec(t, pool, `INSERT INTO profile_members (account_id, profile_id, role) VALUES ($1, $2, 'self')`, account, profile)
	exec(t, pool, `INSERT INTO profile_details (profile_id, gender, bio) VALUES ($1, 'female', $2)`, profile, name+"-bio <script>")
	exec(t, pool, `INSERT INTO partner_preferences (profile_id, seeking, communities) VALUES ($1, 'groom', $2)`, profile, []string{name + "-community", "Other"})
	exec(t, pool, `INSERT INTO settings (profile_id) VALUES ($1)`, profile)
	exec(t, pool, `INSERT INTO profile_photos (profile_id, object_key, position) VALUES ($1, $2, 0)`, profile, name+"-photo.jpg")
	exec(t, pool, `INSERT INTO birth_details (profile_id, name_at_birth, birth_time, birth_place, timezone, latitude, longitude) VALUES ($1, $2, '04:05', 'Jaffna', 'Asia/Colombo', 9.6, 80)`, profile, name+"-born")
	exec(t, pool, `INSERT INTO charts (profile_id, birth_resolved, vakya, thirukanitham, western, numerology, versions, vakya_nakshatra, thiru_nakshatra, vakya_dosha, thiru_dosha, computed_at)
		VALUES ($1, '{}', jsonb_build_object('chart', $2::text), '{}', '{}', '{}', '{}', 1, 1, false, false, NOW())`, profile, name+"-vakya")
	exec(t, pool, `WITH p AS (INSERT INTO posts (profile_id, caption) VALUES ($1, $2) RETURNING id) INSERT INTO post_media SELECT id, 0, $3, 1, 1 FROM p`,
		profile, name+"-caption", name+"-post.jpg")
	exec(t, pool, `WITH d AS (INSERT INTO identity_docs (person_id, type, country, number_hash) VALUES ($1, 'ic', 'LK', $2) RETURNING id)
		INSERT INTO verification_requests (person_id, identity_doc_id, spoken_code, document_front_key, selfie_video_key, decision_reason)
		SELECT $1, id, '1234', $3, $3, $4 FROM d`, human, sum[:], name+"-idfile", name+"-decision")
	exec(t, pool, `INSERT INTO subscriptions (account_id, plan, source, external_id, transaction_id, expires_at, signed_at) VALUES ($1, 'basic', 'apple', $2, $2, NOW(), NOW())`, account, name+"-payment")
	return account, profile
}

func TestCopyOfMyData(t *testing.T) {
	pool := dbtest.New(t)
	quiet := slog.New(slog.DiscardHandler)
	sessions, err := auth.New(pool, quiet, nil, nil, auth.Config{})
	if err != nil {
		t.Fatal(err)
	}
	handler := sessions.RequireSession(export.New(pool, storage.NewUploads(pool, storagetest.New(t), quiet), quiet))
	get := func(token string) *httptest.ResponseRecorder {
		req := httptest.NewRequest("GET", "/v1/me/export", nil)
		req.Header.Set("Authorization", "Bearer "+token)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		return rec
	}

	mine, me := person(t, pool, "amaya")
	theirs, them := person(t, pool, "ruwan")
	var conversation string
	if err := pool.QueryRow(ctx, `
WITH i AS (INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'accepted') RETURNING id),
     m AS (INSERT INTO matches (profile_a_id, profile_b_id, interest_id) SELECT LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), id FROM i RETURNING id)
INSERT INTO conversations (match_id) SELECT id FROM m RETURNING id::text`, me, them).Scan(&conversation); err != nil {
		t.Fatal(err)
	}
	say := `INSERT INTO messages (conversation_id, sender_profile_id, client_id, type, body, object_key) VALUES ($1, $2, gen_random_uuid(), $3, $4, $5)`
	exec(t, pool, say, conversation, me, "text", "amaya-message", nil)
	exec(t, pool, say, conversation, me, "photo", "", "amaya-chat.jpg")
	exec(t, pool, say, conversation, them, "text", "ruwan-message", nil)
	exec(t, pool, `INSERT INTO likes (post_id, profile_id) SELECT id, $1 FROM posts WHERE profile_id = $2`, me, them)
	exec(t, pool, `INSERT INTO saved_posts (post_id, profile_id) SELECT id, $1 FROM posts WHERE profile_id = $2`, me, them)
	exec(t, pool, `INSERT INTO muted_profiles (profile_id, muted_profile_id) VALUES ($1, $2)`, me, them)
	exec(t, pool, `INSERT INTO follows (follower_profile_id, followed_profile_id) VALUES ($1, $2)`, me, them)
	exec(t, pool, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, me, them)
	report := `INSERT INTO reports (reporter_account_id, profile_id, reason, details) VALUES ($1, $2, 'other', $3)`
	exec(t, pool, report, mine, them, "amaya-report")
	exec(t, pool, report, theirs, me, "ruwan-report")

	// Suspended and without a plan, it is still their data.
	exec(t, pool, `UPDATE accounts SET status = 'suspended', plan_until = NOW() - INTERVAL '1 day' WHERE id = $1`, mine)
	rec := get("amaya")
	body := rec.Body.String()
	if rec.Code != http.StatusOK || !strings.HasPrefix(rec.Header().Get("Content-Type"), "text/html") || rec.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("%d %v %s", rec.Code, rec.Header(), body)
	}
	for _, want := range []string{
		"amaya-legal", "amaya-login", "amaya@example.com", "amaya-first", "amaya-last", "amaya-bio &lt;script&gt;", "amaya-community", "amaya-photo.jpg",
		"amaya-born", "amaya-vakya", "amaya-caption", "amaya-post.jpg", "amaya-decision", "amaya-payment", "amaya-message", "amaya-report",
		"26 October 1996", "04:05", "X-Amz-Expires=604800", "To @ruwan",
		"Account<", "Reactions to posts<", "People you follow<", "Posts you saved<", "posts you don", "Matches<", "People you blocked<", "Settings<",
	} {
		if !strings.Contains(body, want) {
			t.Errorf("%q is missing", want)
		}
	}
	for _, secret := range []string{"ruwan-", "ruwan@", "amaya-idfile", "<script"} {
		if strings.Contains(body, secret) {
			t.Errorf("%q must not be there", secret)
		}
	}

	// Before sign-up is finished
	sum := sha256.Sum256([]byte("new"))
	exec(t, pool, `WITH p AS (INSERT INTO people DEFAULT VALUES RETURNING id), a AS (INSERT INTO accounts (person_id) SELECT id FROM p RETURNING id)
		INSERT INTO sessions (account_id, token_hash, expires_at) SELECT id, $1, NOW() + INTERVAL '1 day' FROM a`, sum[:])
	if rec := get("new"); rec.Code != http.StatusOK || strings.Contains(rec.Body.String(), "amaya") {
		t.Errorf("without a profile: %d", rec.Code)
	}
	if rec := get("nobody"); rec.Code != http.StatusUnauthorized {
		t.Errorf("without a session: %d", rec.Code)
	}
}

// Every table is either in the copy or left out for a reason, so that a new one
// is never forgotten.
func TestEveryTableIsConsidered(t *testing.T) {
	in := strings.Fields(`accounts login_methods sessions devices subscriptions people identity_docs verification_requests
		profiles profile_details profile_photos partner_preferences settings birth_details charts posts post_media likes follows saved_posts muted_profiles
		interests matches conversations read_markers messages blocks reports`)
	out := map[string]string{
		"profile_members":    "only links the account to the profile",
		"verification_codes": "random, for a few minutes",
		"verification_views": "which reviewer looked",
		"banned_identifiers": "scrambled, not linked to an account",
		"used_trials":        "scrambled, not linked to an account",
		"payment_events":     "Apple's messages; subscriptions has their contents",
		"disputes":           "nothing writes to it yet",
		"admin_actions":      "our own record of decisions",
		"uploads":            "only while a file is being sent",
		"jobs":               "work for the server",
	}
	for _, name := range in {
		out[name] = ""
	}
	pool := dbtest.New(t)
	rows, err := pool.Query(ctx, `SELECT table_name::text FROM information_schema.tables WHERE table_schema = current_schema() AND table_type = 'BASE TABLE'`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			t.Fatal(err)
		}
		n++
		if _, ok := out[name]; !ok && !strings.Contains(name, "migration") {
			t.Errorf("table %s: add it to the copy of someone's data, or say here why not", name)
		}
	}
	if n < len(out) {
		t.Errorf("only %d tables found", n)
	}
}
