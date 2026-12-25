package matching

import (
	"context"
	"log/slog"
	"time"

	"golang.org/x/sync/errgroup"
)

// Orchestrator runs engines for a pair of people.
type Orchestrator struct {
	registry *Registry
	logger   *slog.Logger
}

// NewOrchestrator returns an Orchestrator for the engines in reg.
func NewOrchestrator(reg *Registry, logger *slog.Logger) *Orchestrator {
	return &Orchestrator{registry: reg, logger: logger}
}

// Evaluate compares target with requester, using the requester's options and
// these engines, or every engine if there are none.
func (o *Orchestrator) Evaluate(ctx context.Context, requester, target UserProfile, engines []EngineID, opts MatchOptions) (MatchReport, error) {
	if len(engines) == 0 {
		engines = o.registry.IDs()
	}
	matchers, err := o.registry.Resolve(engines)
	if err != nil {
		return MatchReport{}, err
	}
	opts.Dealbreakers = opts.Dealbreakers.WithDefaults()
	opts.RequireSevvaiCompatible = opts.Dealbreakers.SevvaiRequired()
	report := MatchReport{Results: o.run(ctx, matchers, requester, target, opts), BlockedBy: []string{}}
	for _, r := range report.Results {
		for _, f := range r.DealbreakersFailed {
			report.BlockedBy = append(report.BlockedBy, string(r.Engine)+": "+f)
		}
	}
	return report, nil
}

// run evaluates every engine concurrently. A failing or panicking engine
// yields a StatusError block; the others are unaffected.
func (o *Orchestrator) run(ctx context.Context, matchers []Matcher, requester, target UserProfile, opts MatchOptions) []EngineResult {
	results := make([]EngineResult, len(matchers))
	var g errgroup.Group
	for i, m := range matchers {
		g.Go(func() error {
			start := time.Now()
			defer func() {
				if p := recover(); p != nil {
					o.logger.Error("match engine panicked", "engine", m.ID(), "panic", p)
					results[i] = errorResult(m)
				}
				results[i].DurationMicros = time.Since(start).Microseconds()
			}()
			res, err := m.Evaluate(ctx, requester, target, opts)
			if err != nil {
				o.logger.Error("match engine failed", "engine", m.ID(), "error", err)
				res = errorResult(m)
			}
			res.Engine, res.Version = m.ID(), m.Version()
			if res.DealbreakersFailed == nil {
				res.DealbreakersFailed = []string{}
			}
			if res.Factors == nil {
				res.Factors = []Factor{}
			}
			results[i] = res
			return nil
		})
	}
	_ = g.Wait() // goroutines never return errors; failures are per-engine results
	return results
}

func errorResult(m Matcher) EngineResult {
	return EngineResult{
		Engine: m.ID(), Version: m.Version(), Status: StatusError,
		Message: "engine failed; see server logs", DealbreakersFailed: []string{}, Factors: []Factor{},
	}
}
