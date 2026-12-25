// Package dbtest gives integration tests a clean, migrated database.
//
// Tests wipe the database they run on, so this package refuses any database
// whose name does not end in "_test".
package dbtest

import (
	"context"
	"fmt"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/database"
)

// lockKey makes packages that `go test` runs in parallel take turns.
const lockKey = 727115002

// checkName returns an error unless name is clearly a test database.
func checkName(name string) error {
	if !strings.HasSuffix(name, "_test") {
		return fmt.Errorf("refusing to run tests on database %q: they erase everything, so its name must end in _test", name)
	}
	return nil
}

// Empty returns a pool on a completely empty TEST_DATABASE_URL database, held
// exclusively until the test ends. It skips the test when the variable is
// unset; `make test` always sets it.
func Empty(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set (use make test)")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()

	lock, err := pgx.Connect(ctx, dsn)
	if err != nil {
		t.Fatalf("connect to test database: %v", err)
	}
	t.Cleanup(func() { _ = lock.Close(context.Background()) }) // also releases the lock

	// Ask the server, not the URL, which database this really is.
	var name string
	if err := lock.QueryRow(ctx, `SELECT current_database()`).Scan(&name); err != nil {
		t.Fatal(err)
	}
	if err := checkName(name); err != nil {
		t.Fatal(err)
	}
	if _, err := lock.Exec(ctx, `SELECT pg_advisory_lock($1)`, lockKey); err != nil {
		t.Fatalf("lock test database: %v", err)
	}
	if _, err := lock.Exec(ctx, `DROP SCHEMA public CASCADE`); err != nil {
		t.Fatalf("reset test database: %v", err)
	}
	if _, err := lock.Exec(ctx, `CREATE SCHEMA public`); err != nil {
		t.Fatalf("reset test database: %v", err)
	}

	pool, err := database.NewPool(ctx, dsn, 4)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

// New is Empty with every migration applied.
func New(t *testing.T) *pgxpool.Pool {
	t.Helper()
	pool := Empty(t)
	if err := database.Migrate(context.Background(), pool); err != nil {
		t.Fatal(err)
	}
	return pool
}
