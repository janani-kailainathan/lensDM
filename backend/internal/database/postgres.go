// Package database owns the PostgreSQL connection pool and schema migrations.
package database

import (
	"context"
	_ "embed"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations.sql
var migrationsSQL string

// HNSWEfSearch bounds how many candidates one HNSW index scan can return.
// Feed pagination (offset+limit) must stay at or below this value.
const HNSWEfSearch = 100

// NewPool creates a small, memory-conscious pgx pool and waits (with
// back-off) until the database is reachable, which smooths container start-up.
func NewPool(ctx context.Context, databaseURL string, maxConns int32) (*pgxpool.Pool, error) {
	cfg, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		return nil, fmt.Errorf("parse DATABASE_URL: %w", err)
	}

	cfg.MaxConns = maxConns
	cfg.MinConns = 0 // hold no idle connections when traffic is zero
	cfg.MaxConnLifetime = time.Hour
	cfg.MaxConnIdleTime = 5 * time.Minute
	cfg.HealthCheckPeriod = time.Minute
	// Each cached prepared statement costs RAM on both sides; the API uses
	// only a handful of distinct queries.
	cfg.ConnConfig.StatementCacheCapacity = 64
	cfg.ConnConfig.DescriptionCacheCapacity = 64
	cfg.AfterConnect = func(ctx context.Context, conn *pgx.Conn) error {
		// Setting a placeholder GUC is legal before the vector extension is
		// loaded; pgvector adopts the value when it initialises.
		_, err := conn.Exec(ctx, fmt.Sprintf("SET hnsw.ef_search = %d", HNSWEfSearch))
		return err
	}

	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, fmt.Errorf("create pool: %w", err)
	}

	if err := waitForDB(ctx, pool); err != nil {
		pool.Close()
		return nil, err
	}
	return pool, nil
}

func waitForDB(ctx context.Context, pool *pgxpool.Pool) error {
	const attempts = 10
	backoff := 250 * time.Millisecond
	var lastErr error
	for i := 0; i < attempts; i++ {
		pingCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
		lastErr = pool.Ping(pingCtx)
		cancel()
		if lastErr == nil {
			return nil
		}
		select {
		case <-ctx.Done():
			return errors.Join(ctx.Err(), lastErr)
		case <-time.After(backoff):
		}
		if backoff < 4*time.Second {
			backoff *= 2
		}
	}
	return fmt.Errorf("database unreachable after %d attempts: %w", attempts, lastErr)
}

// Migrate applies migrations.sql. The script is idempotent and runs inside a
// single implicit transaction guarded by an advisory lock.
func Migrate(ctx context.Context, pool *pgxpool.Pool) error {
	conn, err := pool.Acquire(ctx)
	if err != nil {
		return fmt.Errorf("acquire connection for migrations: %w", err)
	}
	defer conn.Release()

	// PgConn().Exec uses the simple query protocol, which accepts multiple
	// statements in one round trip.
	if _, err := conn.Conn().PgConn().Exec(ctx, migrationsSQL).ReadAll(); err != nil {
		return fmt.Errorf("apply migrations: %w", err)
	}
	return nil
}
