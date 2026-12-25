package profile

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/astrology"
)

// Birth is what a horoscope needs besides the date of birth, which is in the
// profile. It is private.
type Birth struct {
	NameAtBirth string  `json:"name_at_birth"` // in Latin letters, for numerology
	BirthTime   string  `json:"birth_time"`    // HH:MM or HH:MM:SS on the clock there
	BirthPlace  string  `json:"birth_place"`
	Timezone    string  `json:"timezone"`   // such as Asia/Colombo
	UTCOffset   string  `json:"utc_offset"` // only for a time that happened twice
	Latitude    float64 `json:"latitude"`
	Longitude   float64 `json:"longitude"`
	VisibleTo   string  `json:"visible_to"` // who may see the charts: matches or verified
}

// Horoscope is a person's own birth details and charts.
type Horoscope struct {
	Birth       Birth            `json:"birth"`
	DateOfBirth string           `json:"date_of_birth"`
	Charts      astrology.Charts `json:"charts"`
	ComputedAt  time.Time        `json:"computed_at"`
}

// SaveBirth stores birth details and works out every chart.
func (s *Service) SaveBirth(ctx context.Context, profileID string, b Birth) (Horoscope, error) {
	var err error
	if b.NameAtBirth, err = clean("name_at_birth", b.NameAtBirth, 100); err != nil {
		return Horoscope{}, err
	}
	if b.BirthPlace, err = clean("birth_place", b.BirthPlace, 100); err != nil {
		return Horoscope{}, err
	}
	if b.VisibleTo == "" {
		b.VisibleTo = "matches"
	}
	if b.VisibleTo != "matches" && b.VisibleTo != "verified" {
		return Horoscope{}, invalid("visible_to must be matches or verified")
	}
	b.Timezone, b.UTCOffset, b.BirthTime = strings.TrimSpace(b.Timezone), strings.TrimSpace(b.UTCOffset), strings.TrimSpace(b.BirthTime)

	var out Horoscope
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		// The lock keeps the date of birth from changing before we use it.
		var born time.Time
		if err := tx.QueryRow(ctx, `SELECT date_of_birth FROM profiles WHERE id = $1 FOR UPDATE`, profileID).Scan(&born); err != nil {
			return err
		}
		charts, versions, err := compute(b, born)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `
INSERT INTO birth_details (profile_id, name_at_birth, birth_time, birth_place, timezone, utc_offset_hint, latitude, longitude, visible_to)
VALUES ($1, $2, $3::text::time, $4, $5, $6, $7, $8, $9)
ON CONFLICT (profile_id) DO UPDATE SET name_at_birth = EXCLUDED.name_at_birth, birth_time = EXCLUDED.birth_time,
    birth_place = EXCLUDED.birth_place, timezone = EXCLUDED.timezone, utc_offset_hint = EXCLUDED.utc_offset_hint,
    latitude = EXCLUDED.latitude, longitude = EXCLUDED.longitude, visible_to = EXCLUDED.visible_to, updated_at = NOW()`,
			profileID, b.NameAtBirth, b.BirthTime, b.BirthPlace, b.Timezone, b.UTCOffset, b.Latitude, b.Longitude, b.VisibleTo); err != nil {
			return err
		}
		if err := saveCharts(ctx, tx, profileID, charts, versions); err != nil {
			return err
		}
		out, _, err = loadHoroscope(ctx, tx, profileID)
		return err
	})
	return out, err
}

func compute(b Birth, born time.Time) (astrology.Charts, astrology.Versions, error) {
	charts, versions, err := astrology.Compute(astrology.BirthDetails{
		FullName: b.NameAtBirth, BirthDate: born.Format(time.DateOnly), BirthTime: b.BirthTime,
		Timezone: b.Timezone, UTCOffset: b.UTCOffset, Latitude: b.Latitude, Longitude: b.Longitude,
	})
	if errors.Is(err, astrology.ErrInvalidBirth) || errors.Is(err, astrology.ErrNonexistentTime) {
		// The engine uses its own field names.
		return charts, versions, invalid("%s", strings.NewReplacer("full_name", "name_at_birth", "birth_date", "date_of_birth").Replace(err.Error()))
	}
	return charts, versions, err
}

func saveCharts(ctx context.Context, tx pgx.Tx, profileID string, c astrology.Charts, v astrology.Versions) error {
	_, err := tx.Exec(ctx, `
INSERT INTO charts (profile_id, birth_resolved, vakya, thirukanitham, western, numerology, versions,
                    vakya_nakshatra, thiru_nakshatra, vakya_dosha, thiru_dosha, computed_at)
VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, NOW())
ON CONFLICT (profile_id) DO UPDATE SET birth_resolved = EXCLUDED.birth_resolved, vakya = EXCLUDED.vakya,
    thirukanitham = EXCLUDED.thirukanitham, western = EXCLUDED.western, numerology = EXCLUDED.numerology,
    versions = EXCLUDED.versions, vakya_nakshatra = EXCLUDED.vakya_nakshatra, thiru_nakshatra = EXCLUDED.thiru_nakshatra,
    vakya_dosha = EXCLUDED.vakya_dosha, thiru_dosha = EXCLUDED.thiru_dosha, computed_at = EXCLUDED.computed_at`,
		profileID, c.Birth, c.VedicVakya, c.VedicThiru, c.Western, c.Numerology, v,
		c.VedicVakya.Nakshatra, c.VedicThiru.Nakshatra, c.VedicVakya.Dosha.HasDosha, c.VedicThiru.Dosha.HasDosha)
	return err
}

func loadHoroscope(ctx context.Context, db querier, profileID string) (Horoscope, astrology.Versions, error) {
	var h Horoscope
	var v astrology.Versions
	var born time.Time
	b, c := &h.Birth, &h.Charts
	err := db.QueryRow(ctx, `
SELECT p.date_of_birth, b.name_at_birth, to_char(b.birth_time, 'HH24:MI:SS'), b.birth_place, b.timezone, b.utc_offset_hint,
       b.latitude, b.longitude, b.visible_to,
       c.birth_resolved, c.vakya, c.thirukanitham, c.western, c.numerology, c.versions, c.computed_at
FROM birth_details b JOIN profiles p ON p.id = b.profile_id JOIN charts c ON c.profile_id = b.profile_id
WHERE b.profile_id = $1`, profileID).Scan(&born, &b.NameAtBirth, &b.BirthTime, &b.BirthPlace, &b.Timezone, &b.UTCOffset,
		&b.Latitude, &b.Longitude, &b.VisibleTo,
		&c.Birth, &c.VedicVakya, &c.VedicThiru, &c.Western, &c.Numerology, &v, &h.ComputedAt)
	h.DateOfBirth, h.ComputedAt = born.Format(time.DateOnly), h.ComputedAt.UTC()
	return h, v, notFound(err)
}

// recomputeCharts updates stored charts after the date of birth or the engines
// changed. Without birth details there is nothing to do.
func recomputeCharts(ctx context.Context, tx pgx.Tx, profileID string) error {
	var born time.Time
	if err := tx.QueryRow(ctx, `SELECT date_of_birth FROM profiles WHERE id = $1 FOR UPDATE`, profileID).Scan(&born); err != nil {
		return err
	}
	h, _, err := loadHoroscope(ctx, tx, profileID)
	if errors.Is(err, errNotFound) {
		return nil
	}
	if err != nil {
		return err
	}
	charts, versions, err := compute(h.Birth, born)
	if err != nil {
		return err
	}
	return saveCharts(ctx, tx, profileID, charts, versions)
}

// Horoscope returns a person's own charts, updated if our engines improved.
func (s *Service) Horoscope(ctx context.Context, profileID string) (Horoscope, error) {
	h, stored, err := loadHoroscope(ctx, s.pool, profileID)
	if err != nil {
		return Horoscope{}, err
	}
	current, err := astrology.CurrentVersions()
	if err != nil || stored == current {
		return h, err
	}
	if err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error { return recomputeCharts(ctx, tx, profileID) }); err != nil {
		return Horoscope{}, err
	}
	h, _, err = loadHoroscope(ctx, s.pool, profileID)
	return h, err
}

func notFound(err error) error {
	if errors.Is(err, pgx.ErrNoRows) {
		return errNotFound
	}
	return err
}
