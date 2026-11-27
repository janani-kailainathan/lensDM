// Package astrology turns raw birth details into the pre-computed charts the
// matching engines compare: Vakya and Thirukanitham Vedic charts, a Western
// tropical chart and a numerology profile.
package astrology

import (
	"errors"
	"fmt"
	"math"
	"strings"
	"time"
	_ "time/tzdata" // historical zones (e.g. Asia/Colombo 1996–2006) without relying on the host
)

// BirthDetails are the raw, user-supplied facts. They are the single source
// of truth; every chart can be recomputed from them.
type BirthDetails struct {
	FullName  string  `json:"full_name"`
	BirthDate string  `json:"birth_date"` // YYYY-MM-DD, local civil date
	BirthTime string  `json:"birth_time"` // HH:MM or HH:MM:SS, local wall clock
	Timezone  string  `json:"timezone"`   // IANA name, e.g. Asia/Colombo
	Latitude  float64 `json:"latitude"`
	Longitude float64 `json:"longitude"`
	// UTCOffset ("+06:30") picks between the two instants of a wall-clock
	// time that occurs twice when clocks go back. Optional.
	UTCOffset string `json:"utc_offset,omitempty"`
}

// ResolvedBirth is the birth moment as an absolute instant.
type ResolvedBirth struct {
	UTC             time.Time `json:"utc"`
	UTCOffset       string    `json:"utc_offset"` // offset in force at birth, e.g. +06:30
	ZoneAbbrev      string    `json:"zone_abbreviation"`
	LocalMeanTime   string    `json:"local_mean_time"` // solar time at the birth longitude
	Ambiguous       bool      `json:"ambiguous"`       // wall time occurred twice; earliest chosen unless utc_offset given
	OffsetSeconds   int       `json:"-"`
	LocalMeanOffset float64   `json:"-"` // seconds
}

// Validation errors (safe to show to API clients).
var (
	ErrInvalidBirth    = errors.New("invalid birth details")
	ErrNonexistentTime = errors.New("birth time does not exist in that timezone (clocks were moved forward)")
)

func invalid(format string, args ...any) error {
	return fmt.Errorf("%w: %s", ErrInvalidBirth, fmt.Sprintf(format, args...))
}

// Normalize trims fields and checks ranges.
func (b *BirthDetails) Normalize() error {
	b.FullName = strings.Join(strings.Fields(b.FullName), " ")
	b.BirthDate = strings.TrimSpace(b.BirthDate)
	b.BirthTime = strings.TrimSpace(b.BirthTime)
	b.Timezone = strings.TrimSpace(b.Timezone)
	b.UTCOffset = strings.TrimSpace(b.UTCOffset)
	switch {
	case b.FullName == "":
		return invalid("full_name is required")
	case len(b.FullName) > 200:
		return invalid("full_name is longer than 200 bytes")
	case math.IsNaN(b.Latitude) || b.Latitude < -90 || b.Latitude > 90:
		return invalid("latitude must be between -90 and 90")
	case math.IsNaN(b.Longitude) || b.Longitude < -180 || b.Longitude > 180:
		return invalid("longitude must be between -180 and 180")
	case b.Timezone == "":
		return invalid("timezone is required (IANA name such as Asia/Colombo)")
	}
	if strings.Count(b.BirthTime, ":") == 1 {
		b.BirthTime += ":00"
	}
	return nil
}

// Resolve converts the local wall-clock birth time to UTC using the
// historical rules of the IANA zone (embedded tzdata), and reports Local
// Mean Time at the birth longitude.
func (b BirthDetails) Resolve() (ResolvedBirth, error) {
	loc, err := time.LoadLocation(b.Timezone)
	if err != nil || b.Timezone == "Local" {
		return ResolvedBirth{}, invalid("unknown timezone %q", b.Timezone)
	}
	wall, err := time.Parse(time.DateTime, b.BirthDate+" "+b.BirthTime)
	if err != nil {
		return ResolvedBirth{}, invalid("birth_date must be YYYY-MM-DD and birth_time HH:MM[:SS]")
	}
	if wall.Year() < 1800 || wall.Year() > 2100 {
		return ResolvedBirth{}, invalid("birth year must be between 1800 and 2100")
	}

	candidates := instantsFor(wall, loc)
	if len(candidates) == 0 {
		return ResolvedBirth{}, ErrNonexistentTime
	}
	chosen := candidates[0]
	if b.UTCOffset != "" {
		want, err := parseOffset(b.UTCOffset)
		if err != nil {
			return ResolvedBirth{}, err
		}
		found := false
		for _, c := range candidates {
			if _, off := c.Zone(); off == want {
				chosen, found = c, true
			}
		}
		if !found {
			return ResolvedBirth{}, invalid("utc_offset %s was not in force in %s at that time", b.UTCOffset, b.Timezone)
		}
	}

	abbrev, off := chosen.Zone()
	lmtOffset := b.Longitude / 15 * 3600
	lmt := chosen.UTC().Add(time.Duration(lmtOffset * float64(time.Second)))
	return ResolvedBirth{
		UTC:             chosen.UTC(),
		UTCOffset:       formatOffset(off),
		ZoneAbbrev:      abbrev,
		LocalMeanTime:   lmt.Format("2006-01-02T15:04:05"),
		Ambiguous:       len(candidates) > 1,
		OffsetSeconds:   off,
		LocalMeanOffset: lmtOffset,
	}, nil
}

// instantsFor returns every instant (earliest first) whose wall clock in loc
// equals wall: none in a spring-forward gap, two in a fall-back overlap.
func instantsFor(wall time.Time, loc *time.Location) []time.Time {
	asUTC := time.Date(wall.Year(), wall.Month(), wall.Day(), wall.Hour(), wall.Minute(), wall.Second(), 0, time.UTC)
	offsets := map[int]bool{}
	for _, probe := range []time.Duration{-36 * time.Hour, -12 * time.Hour, 0, 12 * time.Hour, 36 * time.Hour} {
		_, off := asUTC.Add(probe).In(loc).Zone()
		offsets[off] = true
	}
	var out []time.Time
	for off := range offsets {
		t := asUTC.Add(-time.Duration(off) * time.Second).In(loc)
		if t.Year() == wall.Year() && t.YearDay() == wall.YearDay() && t.Hour() == wall.Hour() && t.Minute() == wall.Minute() && t.Second() == wall.Second() {
			if _, o := t.Zone(); o == off {
				out = append(out, t)
			}
		}
	}
	// earliest instant first
	for i := 1; i < len(out); i++ {
		for j := i; j > 0 && out[j].Before(out[j-1]); j-- {
			out[j], out[j-1] = out[j-1], out[j]
		}
	}
	return out
}

func parseOffset(s string) (int, error) {
	t, err := time.Parse("-07:00", s)
	if err != nil {
		return 0, invalid("utc_offset must look like +05:30")
	}
	_, off := t.Zone()
	return off, nil
}

func formatOffset(sec int) string {
	sign := '+'
	if sec < 0 {
		sign, sec = '-', -sec
	}
	if sec%60 != 0 {
		return fmt.Sprintf("%c%02d:%02d:%02d", sign, sec/3600, sec%3600/60, sec%60)
	}
	return fmt.Sprintf("%c%02d:%02d", sign, sec/3600, sec%3600/60)
}
