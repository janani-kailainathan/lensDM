package chat

import (
	"context"
	"fmt"
	"log/slog"
	"sync"
	"sync/atomic"
	"time"
)

// BatchStore persists a batch of messages and returns how many rows were
// written. Rows it cannot store (e.g. unknown users, duplicate ids) are
// skipped rather than failing the whole batch.
type BatchStore interface {
	InsertBatch(ctx context.Context, msgs []MessagePacket) (int64, error)
}

// WorkerConfig tunes the persistence pipeline.
type WorkerConfig struct {
	BatchSize     int           // flush when a batch reaches this many messages (50)
	FlushInterval time.Duration // ...or when this much time has passed (2s)
	Workers       int           // concurrent flushers
	QueueSize     int           // buffered channel capacity
	MaxAttempts   int           // insert attempts per batch before dropping it
	RetryBackoff  time.Duration // first retry delay; doubles each attempt
	WriteTimeout  time.Duration // per-attempt database timeout
}

func (c *WorkerConfig) setDefaults() {
	if c.BatchSize <= 0 {
		c.BatchSize = 50
	}
	if c.FlushInterval <= 0 {
		c.FlushInterval = 2 * time.Second
	}
	if c.Workers <= 0 {
		c.Workers = 1
	}
	if c.QueueSize <= 0 {
		c.QueueSize = 8192
	}
	if c.MaxAttempts <= 0 {
		c.MaxAttempts = 3
	}
	if c.RetryBackoff <= 0 {
		c.RetryBackoff = 200 * time.Millisecond
	}
	if c.WriteTimeout <= 0 {
		c.WriteTimeout = 5 * time.Second
	}
}

// WorkerStats is a point-in-time snapshot of pipeline counters.
type WorkerStats struct {
	Queued    int    `json:"queued"`
	Persisted uint64 `json:"persisted"`
	Skipped   uint64 `json:"skipped"`  // rejected by the store (unknown user, duplicate)
	Dropped   uint64 `json:"dropped"`  // lost after exhausting retries
	Rejected  uint64 `json:"rejected"` // refused at Enqueue (queue full / closed)
}

// Worker batches chat messages from a buffered channel into Postgres.
type Worker struct {
	store  BatchStore
	cfg    WorkerConfig
	logger *slog.Logger

	queue  chan MessagePacket
	mu     sync.RWMutex // guards closed vs. sends on queue
	closed bool
	wg     sync.WaitGroup

	persisted atomic.Uint64
	skipped   atomic.Uint64
	dropped   atomic.Uint64
	rejected  atomic.Uint64
}

// NewWorker creates a worker pool. Call Start to begin consuming.
func NewWorker(store BatchStore, cfg WorkerConfig, logger *slog.Logger) *Worker {
	cfg.setDefaults()
	return &Worker{
		store:  store,
		cfg:    cfg,
		logger: logger,
		queue:  make(chan MessagePacket, cfg.QueueSize),
	}
}

// Start launches the flusher goroutines.
func (w *Worker) Start() {
	for i := 0; i < w.cfg.Workers; i++ {
		w.wg.Add(1)
		go w.run()
	}
}

// Enqueue hands a message to the pipeline without ever blocking. It returns
// false if the queue is full or the worker is shut down.
func (w *Worker) Enqueue(pkt MessagePacket) bool {
	w.mu.RLock()
	defer w.mu.RUnlock()
	if w.closed {
		w.rejected.Add(1)
		return false
	}
	select {
	case w.queue <- pkt:
		return true
	default:
		w.rejected.Add(1)
		return false
	}
}

// Close stops accepting messages, flushes everything already queued and
// waits for the flushers to finish (or ctx to expire).
func (w *Worker) Close(ctx context.Context) error {
	w.mu.Lock()
	if !w.closed {
		w.closed = true
		close(w.queue)
	}
	w.mu.Unlock()

	done := make(chan struct{})
	go func() {
		w.wg.Wait()
		close(done)
	}()
	select {
	case <-done:
		return nil
	case <-ctx.Done():
		return fmt.Errorf("chat worker: %d messages still queued: %w", len(w.queue), ctx.Err())
	}
}

// Stats returns current counters.
func (w *Worker) Stats() WorkerStats {
	return WorkerStats{
		Queued:    len(w.queue),
		Persisted: w.persisted.Load(),
		Skipped:   w.skipped.Load(),
		Dropped:   w.dropped.Load(),
		Rejected:  w.rejected.Load(),
	}
}

func (w *Worker) run() {
	defer w.wg.Done()
	batch := make([]MessagePacket, 0, w.cfg.BatchSize)
	ticker := time.NewTicker(w.cfg.FlushInterval)
	defer ticker.Stop()

	for {
		select {
		case pkt, ok := <-w.queue:
			if !ok {
				w.flush(batch)
				return
			}
			batch = append(batch, pkt)
			if len(batch) >= w.cfg.BatchSize {
				w.flush(batch)
				batch = batch[:0]
			}
		case <-ticker.C:
			if len(batch) > 0 {
				w.flush(batch)
				batch = batch[:0]
			}
		}
	}
}

// flush writes one batch with bounded exponential-backoff retries. The store
// must not retain the slice: it is reused for the next batch.
func (w *Worker) flush(batch []MessagePacket) {
	if len(batch) == 0 {
		return
	}
	backoff := w.cfg.RetryBackoff
	for attempt := 1; ; attempt++ {
		ctx, cancel := context.WithTimeout(context.Background(), w.cfg.WriteTimeout)
		n, err := w.store.InsertBatch(ctx, batch)
		cancel()
		if err == nil {
			w.persisted.Add(uint64(n))
			if skipped := int64(len(batch)) - n; skipped > 0 {
				w.skipped.Add(uint64(skipped))
				w.logger.Warn("chat batch rows skipped (unknown user or duplicate id)",
					"batch", len(batch), "skipped", skipped)
			}
			return
		}
		if attempt >= w.cfg.MaxAttempts {
			w.dropped.Add(uint64(len(batch)))
			w.logger.Error("dropping chat batch after retries",
				"batch", len(batch), "attempts", attempt, "error", err)
			return
		}
		w.logger.Warn("chat batch insert failed; retrying",
			"batch", len(batch), "attempt", attempt, "backoff", backoff, "error", err)
		time.Sleep(backoff)
		backoff *= 2
	}
}
