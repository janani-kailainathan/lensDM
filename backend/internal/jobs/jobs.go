// Package jobs runs background work stored in Postgres, so a restart loses
// nothing. A job may run more than once: handlers must tolerate that.
package jobs

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	pollInterval = time.Minute
	runTimeout   = time.Minute
	lockFor      = 5 * time.Minute // longer than runTimeout: a crashed job is retried after this
	maxAttempts  = 12              // spread over about two days
	maxBackoff   = 6 * time.Hour
)

// Handler does the work of one job. An error means "try again later".
type Handler func(ctx context.Context, payload json.RawMessage) error

// Execer is a pool or a transaction.
type Execer interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
}

// Enqueue adds a job. Pass the transaction that makes the change the job
// belongs to, so both happen or neither does. Call Runner.Wake after commit.
func Enqueue(ctx context.Context, db Execer, kind string, payload any) error {
	raw, err := json.Marshal(payload)
	if err != nil {
		return fmt.Errorf("encode %s job: %w", kind, err)
	}
	_, err = db.Exec(ctx, `INSERT INTO jobs (kind, payload) VALUES ($1, $2)`, kind, raw)
	return err
}

// Runner runs due jobs one at a time.
type Runner struct {
	pool     *pgxpool.Pool
	logger   *slog.Logger
	handlers map[string]Handler
	kinds    []string
	wake     chan struct{}
	periodic []*periodic
}

type periodic struct {
	name  string
	every time.Duration
	run   func(context.Context) error
	next  time.Time
}

// Every also runs f at start-up and then about once per interval. With several
// servers each runs it, so f must allow that. Call it before Run.
func (r *Runner) Every(interval time.Duration, name string, f func(context.Context) error) {
	r.periodic = append(r.periodic, &periodic{name: name, every: interval, run: f})
}

func (r *Runner) runPeriodic(ctx context.Context) {
	for _, p := range r.periodic {
		if ctx.Err() != nil || time.Now().Before(p.next) {
			continue
		}
		p.next = time.Now().Add(p.every)
		runCtx, cancel := context.WithTimeout(ctx, lockFor)
		err := safely(runCtx, func(ctx context.Context, _ json.RawMessage) error { return p.run(ctx) }, nil)
		cancel()
		if err != nil && ctx.Err() == nil {
			r.logger.Error("periodic job failed", "name", p.name, "error", err)
		}
	}
}

// NewRunner returns a runner for the given job kinds.
func NewRunner(pool *pgxpool.Pool, logger *slog.Logger, handlers map[string]Handler) *Runner {
	r := &Runner{pool: pool, logger: logger, handlers: handlers, wake: make(chan struct{}, 1)}
	for kind := range handlers {
		r.kinds = append(r.kinds, kind)
	}
	return r
}

// Wake makes the runner look for work now instead of at the next poll.
func (r *Runner) Wake() {
	select {
	case r.wake <- struct{}{}:
	default: // already woken
	}
}

// Run works until ctx is cancelled.
func (r *Runner) Run(ctx context.Context) {
	ticker := time.NewTicker(pollInterval)
	defer ticker.Stop()
	for {
		if err := r.RunDue(ctx); err != nil && ctx.Err() == nil {
			r.logger.Error("background jobs", "error", err)
		}
		r.runPeriodic(ctx)
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		case <-r.wake:
		}
	}
}

// DeleteOld removes jobs that finished more than a week ago, and notifications
// that were given up. Other failed jobs stay: they need a person.
func (r *Runner) DeleteOld(ctx context.Context) error {
	_, err := r.pool.Exec(ctx, `
DELETE FROM jobs WHERE finished_at < NOW() - INTERVAL '7 days'
OR (finished_at IS NULL AND attempts >= $1 AND kind = 'push' AND created_at < NOW() - INTERVAL '7 days')`, maxAttempts)
	return err
}

// RunDue runs every job that is due now.
func (r *Runner) RunDue(ctx context.Context) error {
	for ctx.Err() == nil {
		found, err := r.runOne(ctx)
		if err != nil || !found {
			return err
		}
	}
	return ctx.Err()
}

func (r *Runner) runOne(ctx context.Context) (bool, error) {
	var id int64
	var kind string
	var payload json.RawMessage
	var attempts int
	err := r.pool.QueryRow(ctx, `
UPDATE jobs SET attempts = attempts + 1, locked_until = NOW() + $1
WHERE id = (
    SELECT id FROM jobs
    WHERE finished_at IS NULL AND run_at <= NOW() AND attempts < $2 AND kind = ANY($3)
      AND (locked_until IS NULL OR locked_until < NOW())
    ORDER BY run_at LIMIT 1
    FOR UPDATE SKIP LOCKED)
RETURNING id, kind, payload, attempts`, lockFor, maxAttempts, r.kinds).Scan(&id, &kind, &payload, &attempts)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, fmt.Errorf("claim job: %w", err)
	}

	runCtx, cancel := context.WithTimeout(ctx, runTimeout)
	jobErr := safely(runCtx, r.handlers[kind], payload)
	cancel()

	// Record the result even if the server is shutting down.
	saveCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
	defer cancel()
	if jobErr == nil {
		// The payload may hold personal data, so do not keep it.
		_, err = r.pool.Exec(saveCtx, `UPDATE jobs SET finished_at = NOW(), locked_until = NULL, last_error = NULL, payload = '{}' WHERE id = $1`, id)
		return true, err
	}
	level := slog.LevelWarn
	if attempts >= maxAttempts {
		level = slog.LevelError // given up; needs a person
	}
	r.logger.Log(ctx, level, "job failed", "id", id, "kind", kind, "attempt", attempts, "of", maxAttempts, "error", jobErr)
	_, err = r.pool.Exec(saveCtx, `UPDATE jobs SET run_at = NOW() + $2, locked_until = NULL, last_error = $3 WHERE id = $1`,
		id, backoff(attempts), jobErr.Error())
	return true, err
}

func backoff(attempts int) time.Duration {
	return min(time.Minute<<min(attempts-1, 10), maxBackoff)
}

func safely(ctx context.Context, h Handler, payload json.RawMessage) (err error) {
	defer func() {
		if p := recover(); p != nil {
			err = fmt.Errorf("panic: %v", p)
		}
	}()
	return h(ctx, payload)
}
