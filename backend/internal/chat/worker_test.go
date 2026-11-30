package chat

import (
	"context"
	"errors"
	"fmt"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"

	"lensdm/internal/database"
)

type fakeStore struct {
	mu       sync.Mutex
	batches  [][]MessagePacket
	failures int // fail this many calls before succeeding
	calls    int
	flushed  chan int
}

func newFakeStore() *fakeStore { return &fakeStore{flushed: make(chan int, 100)} }

func (s *fakeStore) InsertBatch(_ context.Context, msgs []MessagePacket) (int64, error) {
	s.mu.Lock()
	s.calls++
	if s.failures > 0 {
		s.failures--
		s.mu.Unlock()
		return 0, errors.New("db unavailable")
	}
	cp := append([]MessagePacket(nil), msgs...) // worker reuses its slice
	s.batches = append(s.batches, cp)
	s.mu.Unlock()
	s.flushed <- len(cp)
	return int64(len(cp)), nil
}

func (s *fakeStore) total() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := 0
	for _, b := range s.batches {
		n += len(b)
	}
	return n
}

func packets(n int) []MessagePacket {
	out := make([]MessagePacket, n)
	for i := range out {
		out[i] = MessagePacket{ID: uuid.NewString(), Body: fmt.Sprint(i)}
	}
	return out
}

func waitFlush(t *testing.T, s *fakeStore, within time.Duration) int {
	t.Helper()
	select {
	case n := <-s.flushed:
		return n
	case <-time.After(within):
		t.Fatalf("no flush within %v", within)
		return 0
	}
}

func TestWorkerFlushesAtBatchSize(t *testing.T) {
	store := newFakeStore()
	w := NewWorker(store, WorkerConfig{BatchSize: 50, FlushInterval: time.Hour, Workers: 1, QueueSize: 200}, testLogger)
	w.Start()
	defer w.Close(context.Background())

	for _, p := range packets(50) {
		if !w.Enqueue(p) {
			t.Fatal("Enqueue rejected")
		}
	}
	if n := waitFlush(t, store, time.Second); n != 50 {
		t.Errorf("batch size = %d, want 50", n)
	}
}

func TestWorkerFlushesOnInterval(t *testing.T) {
	store := newFakeStore()
	w := NewWorker(store, WorkerConfig{BatchSize: 50, FlushInterval: 50 * time.Millisecond, Workers: 1}, testLogger)
	w.Start()
	defer w.Close(context.Background())

	for _, p := range packets(3) {
		w.Enqueue(p)
	}
	if n := waitFlush(t, store, time.Second); n != 3 {
		t.Errorf("batch size = %d, want 3", n)
	}
}

func TestWorkerCloseDrainsQueue(t *testing.T) {
	store := newFakeStore()
	w := NewWorker(store, WorkerConfig{BatchSize: 50, FlushInterval: time.Hour, Workers: 3, QueueSize: 500}, testLogger)
	w.Start()
	for _, p := range packets(137) {
		if !w.Enqueue(p) {
			t.Fatal("Enqueue rejected")
		}
	}
	if err := w.Close(context.Background()); err != nil {
		t.Fatal(err)
	}
	if got := store.total(); got != 137 {
		t.Errorf("persisted %d, want 137", got)
	}
	if w.Enqueue(packets(1)[0]) {
		t.Error("Enqueue accepted after Close")
	}
	if s := w.Stats(); s.Persisted != 137 || s.Rejected != 1 {
		t.Errorf("stats = %+v", s)
	}
}

func TestWorkerRetriesTransientFailures(t *testing.T) {
	store := newFakeStore()
	store.failures = 2
	w := NewWorker(store, WorkerConfig{BatchSize: 5, FlushInterval: time.Hour, Workers: 1,
		MaxAttempts: 3, RetryBackoff: time.Millisecond}, testLogger)
	w.Start()
	defer w.Close(context.Background())

	for _, p := range packets(5) {
		w.Enqueue(p)
	}
	if n := waitFlush(t, store, time.Second); n != 5 {
		t.Errorf("batch size = %d, want 5", n)
	}
	if store.calls != 3 {
		t.Errorf("InsertBatch calls = %d, want 3", store.calls)
	}
}

func TestWorkerDropsAfterMaxAttempts(t *testing.T) {
	store := newFakeStore()
	store.failures = 100
	w := NewWorker(store, WorkerConfig{BatchSize: 2, FlushInterval: time.Hour, Workers: 1,
		MaxAttempts: 2, RetryBackoff: time.Millisecond}, testLogger)
	w.Start()
	for _, p := range packets(2) {
		w.Enqueue(p)
	}
	if err := w.Close(context.Background()); err != nil {
		t.Fatal(err)
	}
	if s := w.Stats(); s.Dropped != 2 || s.Persisted != 0 {
		t.Errorf("stats = %+v, want 2 dropped", s)
	}
}

func TestWorkerEnqueueNeverBlocks(t *testing.T) {
	w := NewWorker(newFakeStore(), WorkerConfig{QueueSize: 2}, testLogger) // not started
	start := time.Now()
	results := []bool{}
	for _, p := range packets(3) {
		results = append(results, w.Enqueue(p))
	}
	if time.Since(start) > 10*time.Millisecond {
		t.Error("Enqueue blocked on a full queue")
	}
	if !results[0] || !results[1] || results[2] {
		t.Errorf("results = %v, want [true true false]", results)
	}
}

// TestPGStoreIntegration exercises the real batch insert and cursor
// pagination. Set TEST_DATABASE_URL to a pgvector-enabled Postgres to run it.
func TestPGStoreIntegration(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := database.NewPool(ctx, dsn, 4)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close) // runs after the per-row cleanups registered below
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}

	newUser := func() string {
		var id string
		name := "t_" + uuid.NewString()[:8]
		if err := pool.QueryRow(ctx, `INSERT INTO users (username) VALUES ($1) RETURNING id::text`, name).Scan(&id); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1::text::uuid`, id) })
		return id
	}
	alice, bob := newUser(), newUser()
	store := NewPGStore(pool)

	ok, err := store.UserExists(ctx, alice)
	if err != nil || !ok {
		t.Fatalf("UserExists(alice) = %v, %v", ok, err)
	}
	if ok, _ := store.UserExists(ctx, uuid.NewString()); ok {
		t.Fatal("UserExists(random) = true")
	}

	w := NewWorker(store, WorkerConfig{BatchSize: 50, FlushInterval: 20 * time.Millisecond, Workers: 2}, testLogger)
	w.Start()

	base := time.Now().Add(-time.Minute)
	const total = 45
	for i := 0; i < total; i++ {
		from, to := alice, bob
		if i%2 == 1 {
			from, to = bob, alice
		}
		p, err := NewPacket(from, InboundMessage{Type: TypeText, To: to, Body: fmt.Sprintf("msg %02d", i)}, base.Add(time.Duration(i)*time.Millisecond))
		if err != nil {
			t.Fatal(err)
		}
		if !w.Enqueue(p) {
			t.Fatal("Enqueue rejected")
		}
	}
	// A message to a user that does not exist must be skipped, not poison the batch.
	ghost, _ := NewPacket(alice, InboundMessage{Type: TypeText, To: uuid.NewString(), Body: "ghost"}, base)
	w.Enqueue(ghost)
	// Re-delivery of an id already stored is ignored.
	dup, _ := NewPacket(alice, InboundMessage{Type: TypeText, To: bob, Body: "dup"}, base.Add(time.Hour))
	w.Enqueue(dup)
	w.Enqueue(dup)

	if err := w.Close(ctx); err != nil {
		t.Fatal(err)
	}
	if s := w.Stats(); s.Persisted != total+1 || s.Skipped != 2 || s.Dropped != 0 {
		t.Fatalf("stats = %+v, want persisted=%d skipped=2", s, total+1)
	}

	room := RoomID(alice, bob)
	var seen []MessagePacket
	var cursor *Cursor
	pages := 0
	for {
		page, err := store.History(ctx, room, cursor)
		if err != nil {
			t.Fatal(err)
		}
		pages++
		seen = append(seen, page...)
		if len(page) < HistoryPageSize {
			break
		}
		last := page[len(page)-1]
		c, err := ParseCursor(Cursor{CreatedAt: last.CreatedAt, ID: last.ID}.Encode())
		if err != nil {
			t.Fatal(err)
		}
		cursor = &c
	}
	if len(seen) != total+1 {
		t.Fatalf("history returned %d messages, want %d", len(seen), total+1)
	}
	if pages != 3 {
		t.Errorf("pages = %d, want 3 (20+20+6)", pages)
	}
	if seen[0].Body != "dup" || seen[len(seen)-1].Body != "msg 00" {
		t.Errorf("order wrong: first=%q last=%q", seen[0].Body, seen[len(seen)-1].Body)
	}
	for i := 1; i < len(seen); i++ {
		if seen[i].CreatedAt.After(seen[i-1].CreatedAt) {
			t.Fatalf("history not newest-first at %d", i)
		}
	}
}
