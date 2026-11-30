package matching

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

	"lensdm/internal/astrology"
	"lensdm/internal/astrology/numerology"
)

// BirthProfile is a user's stored birth details and pre-computed charts.
type BirthProfile struct {
	UserID        string                 `json:"user_id"`
	Gender        Gender                 `json:"gender"`
	BirthDetails  astrology.BirthDetails `json:"birth_details"`
	Charts        astrology.Charts       `json:"charts"`
	ChartVersions astrology.Versions     `json:"chart_versions"`
	ComputedAt    time.Time              `json:"computed_at"`
}

// PGStore persists profiles, preferences and match reports in Postgres.
type PGStore struct {
	pool   *pgxpool.Pool
	logger *slog.Logger
}

// NewPGStore returns a store backed by pool.
func NewPGStore(pool *pgxpool.Pool, logger *slog.Logger) *PGStore {
	return &PGStore{pool: pool, logger: logger}
}

// ParseGender validates a gender value.
func ParseGender(s string) (Gender, error) {
	switch g := Gender(s); g {
	case Female, Male, Other:
		return g, nil
	}
	return "", fmt.Errorf("%w: gender must be female, male or other", ErrInvalid)
}

// SaveBirthDetails computes every chart and stores them with the raw details.
func (s *PGStore) SaveBirthDetails(ctx context.Context, userID string, gender Gender, b astrology.BirthDetails) (BirthProfile, error) {
	charts, versions, err := astrology.Compute(b)
	if err != nil {
		return BirthProfile{}, err
	}
	_ = b.Normalize() // Compute normalised a copy; store the same canonical form
	p := BirthProfile{UserID: userID, Gender: gender, BirthDetails: b, Charts: charts, ChartVersions: versions, ComputedAt: time.Now().UTC().Truncate(time.Microsecond)}
	if err := s.upsert(ctx, p); err != nil {
		return BirthProfile{}, err
	}
	return p, nil
}

const upsertProfileSQL = `
INSERT INTO birth_profiles (
    user_id, full_name, gender, birth_date, birth_time, timezone, utc_offset_hint,
    latitude, longitude, birth_utc, birth_resolved, vakya_chart, thiru_chart,
    western_chart, numerology, chart_versions, vakya_nakshatra, thiru_nakshatra,
    vakya_dosha, thiru_dosha, western_sun, life_path, computed_at)
VALUES ($1, $2, $3, $4::date, $5::time, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16,
        $17, $18, $19, $20, $21, $22, $23)
ON CONFLICT (user_id) DO UPDATE SET
    full_name = EXCLUDED.full_name, gender = EXCLUDED.gender,
    birth_date = EXCLUDED.birth_date, birth_time = EXCLUDED.birth_time,
    timezone = EXCLUDED.timezone, utc_offset_hint = EXCLUDED.utc_offset_hint,
    latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude,
    birth_utc = EXCLUDED.birth_utc, birth_resolved = EXCLUDED.birth_resolved,
    vakya_chart = EXCLUDED.vakya_chart, thiru_chart = EXCLUDED.thiru_chart,
    western_chart = EXCLUDED.western_chart, numerology = EXCLUDED.numerology,
    chart_versions = EXCLUDED.chart_versions,
    vakya_nakshatra = EXCLUDED.vakya_nakshatra, thiru_nakshatra = EXCLUDED.thiru_nakshatra,
    vakya_dosha = EXCLUDED.vakya_dosha, thiru_dosha = EXCLUDED.thiru_dosha,
    western_sun = EXCLUDED.western_sun, life_path = EXCLUDED.life_path,
    computed_at = EXCLUDED.computed_at, updated_at = NOW()`

func (s *PGStore) upsert(ctx context.Context, p BirthProfile) error {
	c, b := p.Charts, p.BirthDetails
	_, err := s.pool.Exec(ctx, upsertProfileSQL,
		p.UserID, b.FullName, string(p.Gender), b.BirthDate, b.BirthTime, b.Timezone, b.UTCOffset,
		b.Latitude, b.Longitude, c.Birth.UTC, c.Birth, c.VedicVakya, c.VedicThiru,
		c.Western, c.Numerology, p.ChartVersions,
		c.VedicVakya.Nakshatra, c.VedicThiru.Nakshatra,
		c.VedicVakya.Dosha.HasDosha, c.VedicThiru.Dosha.HasDosha,
		c.Western.SunSign, c.Numerology.Pythagorean.LifePath, p.ComputedAt)
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23503" { // foreign_key_violation
		return fmt.Errorf("%w: user %s", ErrNotFound, p.UserID)
	}
	return err
}

const selectProfilesSQL = `
SELECT user_id::text, gender, full_name, birth_date::text, to_char(birth_time, 'HH24:MI:SS'),
       timezone, utc_offset_hint, latitude, longitude, birth_resolved, vakya_chart,
       thiru_chart, western_chart, numerology, chart_versions, computed_at
FROM birth_profiles WHERE user_id = ANY($1::uuid[])`

// BirthProfiles loads stored profiles. Profiles whose chart versions are
// out of date are recomputed from the raw details and saved back first.
func (s *PGStore) BirthProfiles(ctx context.Context, userIDs ...string) (map[string]BirthProfile, error) {
	rows, err := s.pool.Query(ctx, selectProfilesSQL, userIDs)
	if err != nil {
		return nil, err
	}
	out := map[string]BirthProfile{}
	for rows.Next() {
		var p BirthProfile
		var gender string
		c := &p.Charts
		b := &p.BirthDetails
		if err := rows.Scan(&p.UserID, &gender, &b.FullName, &b.BirthDate, &b.BirthTime,
			&b.Timezone, &b.UTCOffset, &b.Latitude, &b.Longitude, &c.Birth, &c.VedicVakya,
			&c.VedicThiru, &c.Western, &c.Numerology, &p.ChartVersions, &p.ComputedAt); err != nil {
			rows.Close()
			return nil, err
		}
		p.Gender = Gender(gender)
		p.ComputedAt = p.ComputedAt.UTC()
		out[p.UserID] = p
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	current, err := astrology.CurrentVersions()
	if err != nil {
		return nil, err
	}
	for id, p := range out {
		if p.ChartVersions == current {
			continue
		}
		s.logger.Info("recomputing stale charts", "user_id", id, "stored", p.ChartVersions, "current", current)
		fresh, err := s.SaveBirthDetails(ctx, id, p.Gender, p.BirthDetails)
		if err != nil {
			return nil, fmt.Errorf("recompute charts for %s: %w", id, err)
		}
		out[id] = fresh
	}
	return out, nil
}

// Profiles implements Store.
func (s *PGStore) Profiles(ctx context.Context, userIDs ...string) (map[string]UserProfile, error) {
	bps, err := s.BirthProfiles(ctx, userIDs...)
	if err != nil {
		return nil, err
	}
	out := make(map[string]UserProfile, len(bps))
	for id, p := range bps {
		out[id] = UserProfile{UserID: id, Gender: p.Gender, Charts: p.Charts, UpdatedAt: p.ComputedAt}
	}
	return out, nil
}

// Preferences implements Store.
func (s *PGStore) Preferences(ctx context.Context, userID string) (Preferences, error) {
	p := Preferences{UserID: userID, PreferredEngines: []EngineID{}, Dealbreakers: Dealbreakers{}.WithDefaults(), NumerologySystem: numerology.Pythagorean}
	var engines []string
	var system string
	var updated time.Time
	err := s.pool.QueryRow(ctx,
		`SELECT preferred_engines, dealbreakers, numerology_system, updated_at FROM match_preferences WHERE user_id = $1`,
		userID).Scan(&engines, &p.Dealbreakers, &system, &updated)
	if errors.Is(err, pgx.ErrNoRows) {
		return p, nil
	}
	if err != nil {
		return Preferences{}, err
	}
	for _, e := range engines {
		p.PreferredEngines = append(p.PreferredEngines, EngineID(e))
	}
	p.NumerologySystem = numerology.System(system)
	p.Dealbreakers = p.Dealbreakers.WithDefaults()
	updated = updated.UTC()
	p.UpdatedAt = &updated
	return p, nil
}

// SavePreferences upserts a user's preferences.
func (s *PGStore) SavePreferences(ctx context.Context, p Preferences) (Preferences, error) {
	engines := make([]string, len(p.PreferredEngines))
	for i, e := range p.PreferredEngines {
		engines[i] = string(e)
	}
	var updated time.Time
	err := s.pool.QueryRow(ctx, `
INSERT INTO match_preferences (user_id, preferred_engines, dealbreakers, numerology_system, updated_at)
VALUES ($1, $2, $3, $4, NOW())
ON CONFLICT (user_id) DO UPDATE SET preferred_engines = EXCLUDED.preferred_engines,
    dealbreakers = EXCLUDED.dealbreakers, numerology_system = EXCLUDED.numerology_system, updated_at = NOW()
RETURNING updated_at`, p.UserID, engines, p.Dealbreakers, string(p.NumerologySystem)).Scan(&updated)
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23503" {
		return Preferences{}, fmt.Errorf("%w: user %s", ErrNotFound, p.UserID)
	}
	if err != nil {
		return Preferences{}, err
	}
	updated = updated.UTC()
	p.UpdatedAt = &updated
	return p, nil
}

// CachedReport implements Store.
func (s *PGStore) CachedReport(ctx context.Context, requesterID, targetID, hash string) (MatchReport, bool, error) {
	var r MatchReport
	err := s.pool.QueryRow(ctx,
		`SELECT report FROM match_requests WHERE requester_id = $1 AND target_id = $2 AND engine_versions_hash = $3`,
		requesterID, targetID, hash).Scan(&r)
	if errors.Is(err, pgx.ErrNoRows) {
		return MatchReport{}, false, nil
	}
	return r, err == nil, err
}

// SaveReport implements Store.
func (s *PGStore) SaveReport(ctx context.Context, r MatchReport) (MatchReport, error) {
	raw, err := json.Marshal(r)
	if err != nil {
		return MatchReport{}, err
	}
	tag, err := s.pool.Exec(ctx, `
INSERT INTO match_requests (id, requester_id, target_id, engine_versions_hash, report, created_at)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (requester_id, target_id, engine_versions_hash) DO NOTHING`,
		r.ID, r.RequesterID, r.TargetID, r.EngineVersionsHash, raw, r.CreatedAt)
	if err != nil {
		return MatchReport{}, err
	}
	if tag.RowsAffected() == 1 {
		return r, nil
	}
	// A concurrent request stored the same report first; serve that one.
	existing, found, err := s.CachedReport(ctx, r.RequesterID, r.TargetID, r.EngineVersionsHash)
	if err != nil || !found {
		return r, err
	}
	existing.Cached = true
	return existing, nil
}
