// Package matching runs pluggable compatibility engines over two users'
// pre-computed charts. Engines register themselves in a Registry; the
// Orchestrator runs the engines a requester prefers concurrently and returns
// one result block per engine. Scores from different systems are never
// blended into a single number.
//
// Adding an engine: implement Matcher in a new file and register it in
// DefaultRegistry. Nothing else changes.
package matching

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"sort"
	"sync"
	"time"

	"lensdm/internal/astrology"
	"lensdm/internal/astrology/numerology"
	"lensdm/internal/astrology/vedic"
)

// EngineID names a compatibility system.
type EngineID string

const (
	EngineVedicVakya         EngineID = "VEDIC_VAKYA"
	EngineVedicThirukanitham EngineID = "VEDIC_THIRUKANITHAM"
	EngineWesternSynastry    EngineID = "WESTERN_SYNASTRY"
	EngineNumerology         EngineID = "NUMEROLOGY"
)

// Matcher is one compatibility engine. Evaluate must only compare the
// pre-computed charts in the profiles (no ephemeris work), must be safe for
// concurrent use, and should return a result with Status UNSUPPORTED (not an
// error) when the pair cannot be judged by this system.
type Matcher interface {
	ID() EngineID
	// Version changes whenever Evaluate can produce a different result for
	// the same input; it keys the match_requests cache.
	Version() string
	Evaluate(ctx context.Context, requester, target UserProfile, opts MatchOptions) (EngineResult, error)
}

// Gender is used only where a system needs bride/groom roles.
type Gender string

const (
	Female Gender = "female"
	Male   Gender = "male"
	Other  Gender = "other"
)

// UserProfile is what engines see: the user's pre-computed charts.
type UserProfile struct {
	UserID    string
	Gender    Gender
	Charts    astrology.Charts
	UpdatedAt time.Time
}

// Dealbreakers are a requester's hard requirements.
type Dealbreakers struct {
	RequireRajjuMatch  bool    `json:"require_rajju_match"`
	RequireVedhaiMatch bool    `json:"require_vedhai_match"`
	RequirePapaSamyam  bool    `json:"require_papa_samyam"`
	MinPoruthams       float64 `json:"min_poruthams"` // 0–10; 0 = no minimum
	// RequireSevvaiCompatible defaults to true (nil = true): an active
	// Sevvai dosha on one side only fails the match.
	RequireSevvaiCompatible *bool `json:"require_sevvai_compatible"`
}

// SevvaiRequired resolves the default-true Sevvai setting.
func (d Dealbreakers) SevvaiRequired() bool {
	return d.RequireSevvaiCompatible == nil || *d.RequireSevvaiCompatible
}

// WithDefaults fills unset fields with their defaults.
func (d Dealbreakers) WithDefaults() Dealbreakers {
	v := d.SevvaiRequired()
	d.RequireSevvaiCompatible = &v
	return d
}

// Validate checks ranges.
func (d Dealbreakers) Validate() error {
	if d.MinPoruthams < 0 || d.MinPoruthams > 10 {
		return fmt.Errorf("%w: min_poruthams must be between 0 and 10", ErrInvalid)
	}
	return nil
}

// MatchOptions carry the requester's preferences into every engine.
type MatchOptions struct {
	Dealbreakers     Dealbreakers
	NumerologySystem numerology.System
	// VedicRules is the porutham/dosha convention (zero value = default).
	// It is part of the report cache key.
	VedicRules vedic.RuleConfig
	// RequireSevvaiCompatible makes a one-sided active Sevvai dosha a
	// dealbreaker and forces NOT_RECOMMENDED. Default true (see
	// DefaultMatchOptions and Dealbreakers.SevvaiRequired).
	RequireSevvaiCompatible bool
}

// DefaultMatchOptions are the options used when a requester set nothing.
func DefaultMatchOptions() MatchOptions {
	return MatchOptions{NumerologySystem: numerology.Pythagorean, VedicRules: vedic.DefaultRules(), RequireSevvaiCompatible: true}
}

// Result statuses.
const (
	StatusOK          = "OK"
	StatusUnsupported = "UNSUPPORTED" // this system cannot judge the pair
	StatusError       = "ERROR"
)

// EngineResult is one engine's verdict, in that engine's own units.
type EngineResult struct {
	Engine             EngineID        `json:"engine"`
	Version            string          `json:"version"`
	Status             string          `json:"status"`
	Score              float64         `json:"score"`
	MaxScore           float64         `json:"max_score"`
	Verdict            string          `json:"verdict,omitempty"` // RECOMMENDED, ACCEPTABLE, NOT_RECOMMENDED
	PassesDealbreakers bool            `json:"passes_dealbreakers"`
	DealbreakersFailed []string        `json:"dealbreakers_failed"`
	Message            string          `json:"message,omitempty"`
	Details            json.RawMessage `json:"details,omitempty"`
	DurationMicros     int64           `json:"duration_us"`
}

// MatchReport holds every requested engine's result. There is deliberately
// no overall score: systems are not comparable.
type MatchReport struct {
	ID                 string         `json:"id"`
	RequesterID        string         `json:"requester_id"`
	TargetID           string         `json:"target_id"`
	EngineVersionsHash string         `json:"engine_versions_hash"`
	Results            []EngineResult `json:"results"`
	BlockedBy          []string       `json:"blocked_by"` // "ENGINE: rule" for every failed dealbreaker
	CreatedAt          time.Time      `json:"created_at"`
	Cached             bool           `json:"cached"`
}

// Errors returned to the HTTP layer.
var (
	ErrInvalid        = errors.New("invalid request")
	ErrUnknownEngine  = errors.New("unknown engine")
	ErrNotFound       = errors.New("not found")
	ErrNoBirthDetails = errors.New("birth details not set")
)

// Registry is a concurrency-safe set of engines.
type Registry struct {
	mu       sync.RWMutex
	matchers map[EngineID]Matcher
}

// NewRegistry returns an empty registry.
func NewRegistry() *Registry { return &Registry{matchers: map[EngineID]Matcher{}} }

// Register adds an engine; registering the same ID twice is an error.
func (r *Registry) Register(m Matcher) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, dup := r.matchers[m.ID()]; dup {
		return fmt.Errorf("matching: engine %s registered twice", m.ID())
	}
	r.matchers[m.ID()] = m
	return nil
}

// Get returns a registered engine.
func (r *Registry) Get(id EngineID) (Matcher, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	m, ok := r.matchers[id]
	return m, ok
}

// IDs lists registered engines in a stable order.
func (r *Registry) IDs() []EngineID {
	r.mu.RLock()
	defer r.mu.RUnlock()
	ids := make([]EngineID, 0, len(r.matchers))
	for id := range r.matchers {
		ids = append(ids, id)
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	return ids
}

// Resolve validates and de-duplicates engine IDs, keeping order.
func (r *Registry) Resolve(ids []EngineID) ([]Matcher, error) {
	var out []Matcher
	var seen []EngineID
	for _, id := range ids {
		if slices.Contains(seen, id) {
			continue
		}
		m, ok := r.Get(id)
		if !ok {
			return nil, fmt.Errorf("%w: %s (registered: %v)", ErrUnknownEngine, id, r.IDs())
		}
		seen = append(seen, id)
		out = append(out, m)
	}
	return out, nil
}

// DefaultRegistry registers the four built-in engines.
func DefaultRegistry() (*Registry, error) {
	r := NewRegistry()
	vakya, err := newVakyaMatcher()
	if err != nil {
		return nil, err
	}
	for _, m := range []Matcher{vakya, thiruMatcher{}, westernMatcher{}, numerologyMatcher{}} {
		if err := r.Register(m); err != nil {
			return nil, err
		}
	}
	return r, nil
}
