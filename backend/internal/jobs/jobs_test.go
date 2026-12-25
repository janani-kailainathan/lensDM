package jobs

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"lensdm/internal/database/dbtest"
)

var (
	ctx   = context.Background()
	quiet = slog.New(slog.DiscardHandler)
)

func TestJobRunsOnceAndForgetsPayload(t *testing.T) {
	pool := dbtest.New(t)
	var runs atomic.Int32
	handlers := map[string]Handler{"greet": func(_ context.Context, p json.RawMessage) error {
		var v struct{ Name string }
		if err := json.Unmarshal(p, &v); err != nil || v.Name != "Amaya" {
			t.Errorf("payload = %s, %v", p, err)
		}
		runs.Add(1)
		time.Sleep(20 * time.Millisecond)
		return nil
	}}
	if err := Enqueue(ctx, pool, "greet", map[string]string{"name": "Amaya"}); err != nil {
		t.Fatal(err)
	}
	if err := Enqueue(ctx, pool, "unknown-to-this-version", nil); err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	for range 3 { // several runners must not share a job
		wg.Go(func() {
			if err := NewRunner(pool, quiet, handlers).RunDue(ctx); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if runs.Load() != 1 {
		t.Errorf("ran %d times, want 1", runs.Load())
	}
	var payload string
	if err := pool.QueryRow(ctx, `SELECT payload::text FROM jobs WHERE kind = 'greet' AND finished_at IS NOT NULL`).Scan(&payload); err != nil || payload != "{}" {
		t.Errorf("payload = %q, %v; want it cleared", payload, err)
	}
}

func TestFailedJobIsRetriedThenGivenUp(t *testing.T) {
	pool := dbtest.New(t)
	runs := 0
	r := NewRunner(pool, quiet, map[string]Handler{"bad": func(context.Context, json.RawMessage) error {
		runs++
		if runs == 2 {
			panic("boom")
		}
		return errors.New("provider down")
	}})
	if err := Enqueue(ctx, pool, "bad", nil); err != nil {
		t.Fatal(err)
	}
	if err := r.RunDue(ctx); err != nil {
		t.Fatal(err)
	}
	if runs != 1 {
		t.Fatalf("ran %d times at once, want a delay before the retry", runs)
	}
	for range maxAttempts + 3 {
		if _, err := pool.Exec(ctx, `UPDATE jobs SET run_at = NOW()`); err != nil {
			t.Fatal(err)
		}
		if err := r.RunDue(ctx); err != nil {
			t.Fatal(err)
		}
	}
	if runs != maxAttempts {
		t.Errorf("ran %d times, want %d", runs, maxAttempts)
	}
	var lastError string
	if err := pool.QueryRow(ctx, `SELECT last_error FROM jobs WHERE finished_at IS NULL`).Scan(&lastError); err != nil || lastError != "provider down" {
		t.Errorf("last_error = %q, %v", lastError, err)
	}
}

func TestBackoff(t *testing.T) {
	if backoff(1) != time.Minute || backoff(3) != 4*time.Minute || backoff(100) != maxBackoff {
		t.Errorf("backoff = %v, %v, %v", backoff(1), backoff(3), backoff(100))
	}
}

func TestEvery(t *testing.T) {
	r := NewRunner(nil, quiet, nil)
	often, rarely := 0, 0
	r.Every(0, "often", func(context.Context) error { often++; panic("must not stop the others") })
	r.Every(time.Hour, "rarely", func(context.Context) error { rarely++; return nil })
	r.runPeriodic(ctx)
	r.runPeriodic(ctx)
	if often != 2 || rarely != 1 {
		t.Errorf("often = %d, rarely = %d", often, rarely)
	}
}
