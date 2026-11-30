package matching

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log/slog"
	"time"

	"github.com/google/uuid"
	"golang.org/x/sync/errgroup"

	"lensdm/internal/astrology/numerology"
)

// Preferences are a user's matching settings.
type Preferences struct {
	UserID           string            `json:"user_id"`
	PreferredEngines []EngineID        `json:"preferred_engines"` // empty = every registered engine
	Dealbreakers     Dealbreakers      `json:"dealbreakers"`
	NumerologySystem numerology.System `json:"numerology_system"`
	UpdatedAt        *time.Time        `json:"updated_at"` // null until saved
}

// Store is the persistence the orchestrator needs.
type Store interface {
	// Profiles returns the profiles that have birth details, keyed by user id.
	Profiles(ctx context.Context, userIDs ...string) (map[string]UserProfile, error)
	// Preferences returns saved preferences, or defaults if none were saved.
	Preferences(ctx context.Context, userID string) (Preferences, error)
	CachedReport(ctx context.Context, requesterID, targetID, hash string) (MatchReport, bool, error)
	// SaveReport stores the report; if one with the same key already exists
	// (a concurrent request), that stored report is returned instead.
	SaveReport(ctx context.Context, r MatchReport) (MatchReport, error)
}

// Orchestrator runs match requests.
type Orchestrator struct {
	registry *Registry
	store    Store
	logger   *slog.Logger
}

// NewOrchestrator wires a registry to a store.
func NewOrchestrator(reg *Registry, store Store, logger *slog.Logger) *Orchestrator {
	return &Orchestrator{registry: reg, store: store, logger: logger}
}

// EvaluateMatchRequest evaluates target for requester with the requester's
// preferred engines (or `engines`, when given) and dealbreakers. Results are
// cached in match_requests keyed by the engine versions and inputs.
func (o *Orchestrator) EvaluateMatchRequest(ctx context.Context, requesterID, targetID string, engines []EngineID) (MatchReport, error) {
	if requesterID == targetID {
		return MatchReport{}, fmt.Errorf("%w: requester and target must differ", ErrInvalid)
	}
	prefs, err := o.store.Preferences(ctx, requesterID)
	if err != nil {
		return MatchReport{}, err
	}
	if len(engines) == 0 {
		engines = prefs.PreferredEngines
	}
	if len(engines) == 0 {
		engines = o.registry.IDs()
	}
	matchers, err := o.registry.Resolve(engines)
	if err != nil {
		return MatchReport{}, err
	}

	profiles, err := o.store.Profiles(ctx, requesterID, targetID)
	if err != nil {
		return MatchReport{}, err
	}
	requester, ok := profiles[requesterID]
	if !ok {
		return MatchReport{}, fmt.Errorf("%w for requester %s", ErrNoBirthDetails, requesterID)
	}
	target, ok := profiles[targetID]
	if !ok {
		return MatchReport{}, fmt.Errorf("%w for target %s", ErrNoBirthDetails, targetID)
	}

	opts := DefaultMatchOptions()
	opts.Dealbreakers = prefs.Dealbreakers.WithDefaults()
	opts.RequireSevvaiCompatible = opts.Dealbreakers.SevvaiRequired()
	if prefs.NumerologySystem != "" {
		opts.NumerologySystem = prefs.NumerologySystem
	}
	hash := reportKey(matchers, opts, requester, target)
	if cached, found, err := o.store.CachedReport(ctx, requesterID, targetID, hash); err != nil {
		return MatchReport{}, err
	} else if found {
		cached.Cached = true
		return cached, nil
	}

	report := MatchReport{
		ID:                 uuid.Must(uuid.NewV7()).String(),
		RequesterID:        requesterID,
		TargetID:           targetID,
		EngineVersionsHash: hash,
		Results:            o.run(ctx, matchers, requester, target, opts),
		BlockedBy:          []string{},
		CreatedAt:          time.Now().UTC().Truncate(time.Microsecond),
	}
	for _, r := range report.Results {
		for _, f := range r.DealbreakersFailed {
			report.BlockedBy = append(report.BlockedBy, string(r.Engine)+": "+f)
		}
	}
	return o.store.SaveReport(ctx, report)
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
		Message: "engine failed; see server logs", DealbreakersFailed: []string{},
	}
}

// reportKey hashes everything that can change a report: the engines and
// their versions, the requester's options, and both users' chart versions.
func reportKey(matchers []Matcher, opts MatchOptions, requester, target UserProfile) string {
	type engine struct{ ID, Version string }
	key := struct {
		Engines         []engine
		Options         MatchOptions
		RequesterCharts time.Time
		RequesterGender Gender
		TargetCharts    time.Time
		TargetGender    Gender
	}{
		Options:         opts,
		RequesterCharts: requester.UpdatedAt.UTC(),
		RequesterGender: requester.Gender,
		TargetCharts:    target.UpdatedAt.UTC(),
		TargetGender:    target.Gender,
	}
	for _, m := range matchers {
		key.Engines = append(key.Engines, engine{string(m.ID()), m.Version()})
	}
	raw, _ := json.Marshal(key)
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:16])
}
