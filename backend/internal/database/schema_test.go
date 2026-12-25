package database_test

import (
	"context"
	"errors"
	"strings"
	"sync"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/database"
	"lensdm/internal/database/dbtest"
)

var ctx = context.Background()

func TestMigrateFromEmptyConcurrentlyAndAgain(t *testing.T) {
	pool := dbtest.Empty(t)
	var wg sync.WaitGroup
	for range 3 { // several servers starting at once
		wg.Go(func() {
			if err := database.Migrate(ctx, pool); err != nil {
				t.Errorf("migrate: %v", err)
			}
		})
	}
	wg.Wait()
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatalf("second run: %v", err)
	}
	var n int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM schema_migrations`).Scan(&n); err != nil || n == 0 {
		t.Fatalf("recorded migrations = %d, err = %v", n, err)
	}
}

func TestMigrateRejectsEditedMigration(t *testing.T) {
	pool := dbtest.New(t)
	exec(t, pool, `UPDATE schema_migrations SET checksum = 'different' WHERE version = 1`)
	if err := database.Migrate(ctx, pool); err == nil || !strings.Contains(err.Error(), "was edited") {
		t.Fatalf("err = %v, want an edited-migration error", err)
	}
}

// After a rollback, the previous program meets a newer schema and must start.
func TestMigrateAcceptsNewerSchema(t *testing.T) {
	pool := dbtest.New(t)
	exec(t, pool, `INSERT INTO schema_migrations (version, name, checksum) VALUES (9999, 'future', 'x')`)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
}

func exec(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) {
	t.Helper()
	if _, err := pool.Exec(ctx, sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

func insertID(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) string {
	t.Helper()
	var id string
	if err := pool.QueryRow(ctx, sql+` RETURNING id::text`, args...).Scan(&id); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
	return id
}

// wantViolation checks that the database itself rejects sql, by constraint name.
func wantViolation(t *testing.T, pool *pgxpool.Pool, constraint, sql string, args ...any) {
	t.Helper()
	_, err := pool.Exec(ctx, sql, args...)
	var pgErr *pgconn.PgError
	if !errors.As(err, &pgErr) || pgErr.ConstraintName != constraint {
		t.Errorf("err = %v, want violation of %s", err, constraint)
	}
}

type user struct{ person, account, profile string }

func newUser(t *testing.T, pool *pgxpool.Pool, handle string) user {
	t.Helper()
	var u user
	u.person = insertID(t, pool, `INSERT INTO people DEFAULT VALUES`)
	u.account = insertID(t, pool, `INSERT INTO accounts (person_id) VALUES ($1)`, u.person)
	u.profile = insertID(t, pool, `INSERT INTO profiles (person_id, handle, first_name, date_of_birth) VALUES ($1, $2, $2, '1998-01-01')`, u.person, handle)
	exec(t, pool, `INSERT INTO profile_members (account_id, profile_id, role) VALUES ($1, $2, 'self')`, u.account, u.profile)
	return u
}

func TestDocumentBelongsToOnePerson(t *testing.T) {
	pool := dbtest.New(t)
	a, b := newUser(t, pool, "aaa"), newUser(t, pool, "bbb")
	const add = `INSERT INTO identity_docs (person_id, type, country, number_hash, status) VALUES ($1, $2, 'LK', $3, $4)`
	exec(t, pool, add, a.person, "ic", []byte{1}, "approved")
	exec(t, pool, add, a.person, "passport", []byte{2}, "approved") // same person, second document
	exec(t, pool, add, b.person, "ic", []byte{1}, "pending")        // may be submitted for review
	wantViolation(t, pool, "identity_docs_approved_key", add, b.person, "ic", []byte{1}, "approved")

	// Once the first is revoked (impersonation), the real owner can have it.
	exec(t, pool, `UPDATE identity_docs SET status = 'revoked' WHERE person_id = $1 AND type = 'ic'`, a.person)
	exec(t, pool, add, b.person, "ic", []byte{1}, "approved")
}

func TestVerifiedPersonNeedsNameAndBirthDate(t *testing.T) {
	pool := dbtest.New(t)
	wantViolation(t, pool, "people_verified_has_details", `INSERT INTO people (verified_at) VALUES (NOW())`)
}

func TestInterestAndMatchRules(t *testing.T) {
	pool := dbtest.New(t)
	a, b := newUser(t, pool, "aaa"), newUser(t, pool, "bbb")
	const send = `INSERT INTO interests (from_profile_id, to_profile_id) VALUES ($1, $2)`
	wantViolation(t, pool, "interests_not_self", send, a.profile, a.profile)
	first := insertID(t, pool, send, a.profile, b.profile)
	wantViolation(t, pool, "interests_pending_pair_key", send, a.profile, b.profile)
	wantViolation(t, pool, "interests_pending_pair_key", send, b.profile, a.profile) // other direction
	exec(t, pool, `UPDATE interests SET status = 'accepted' WHERE id = $1`, first)
	second := insertID(t, pool, send, b.profile, a.profile)

	const match = `INSERT INTO matches (profile_a_id, profile_b_id, interest_id)
	               VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), $3)`
	exec(t, pool, match, a.profile, b.profile, first)
	wantViolation(t, pool, "matches_active_pair_key", match, a.profile, b.profile, second)
	exec(t, pool, `UPDATE matches SET ended_at = NOW(), end_reason = 'unmatch'`)
	exec(t, pool, match, a.profile, b.profile, second) // may match again later
}

func TestPaymentEventIsRecordedOnce(t *testing.T) {
	pool := dbtest.New(t)
	const add = `INSERT INTO payment_events (source, event_id, payload) VALUES ($1, 'e1', '{}')`
	exec(t, pool, add, "apple")
	exec(t, pool, add, "website") // same ID from another provider is a different event
	wantViolation(t, pool, "payment_events_key", add, "apple")
}

func TestDeletingPersonRemovesTheirData(t *testing.T) {
	pool := dbtest.New(t)
	a, b := newUser(t, pool, "aaa"), newUser(t, pool, "bbb")
	interest := insertID(t, pool, `INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'accepted')`, a.profile, b.profile)
	match := insertID(t, pool, `INSERT INTO matches (profile_a_id, profile_b_id, interest_id)
		VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), $3)`, a.profile, b.profile, interest)
	conv := insertID(t, pool, `INSERT INTO conversations (match_id) VALUES ($1)`, match)
	exec(t, pool, `INSERT INTO messages (conversation_id, sender_profile_id, client_id, type, body) VALUES ($1, $2, gen_random_uuid(), 'text', 'hi')`, conv, a.profile)
	exec(t, pool, `INSERT INTO uploads (account_id, bucket, object_key, content_type, size_bytes) VALUES ($1, 'media', 'k', 'image/webp', 1)`, a.account)

	exec(t, pool, `DELETE FROM people WHERE id = $1`, a.person)

	for query, want := range map[string]int{
		`SELECT count(*) FROM accounts`:                         1, // b stays
		`SELECT count(*) FROM profiles`:                         1,
		`SELECT count(*) FROM messages`:                         0,
		`SELECT count(*) FROM uploads WHERE account_id IS NULL`: 1, // kept so the file gets cleaned up
	} {
		var n int
		if err := pool.QueryRow(ctx, query).Scan(&n); err != nil || n != want {
			t.Errorf("%s = %d (err %v), want %d", query, n, err, want)
		}
	}
}
