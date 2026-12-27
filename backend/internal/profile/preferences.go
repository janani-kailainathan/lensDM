package profile

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"

	"lensdm/internal/astrology/numerology"
	"lensdm/internal/matching"
)

// Preferences describe who someone hopes to meet.
type Preferences struct {
	Seeking          string                `json:"seeking"` // bride or groom
	MinAge           int                   `json:"min_age"`
	MaxAge           int                   `json:"max_age"`
	Communities      []string              `json:"communities"`       // empty = any
	PreferredEngines []matching.EngineID   `json:"preferred_engines"` // empty = all
	Dealbreakers     matching.Dealbreakers `json:"dealbreakers"`
	NumerologySystem numerology.System     `json:"numerology_system"`
}

// SavePreferences replaces someone's preferences.
func (s *Service) SavePreferences(ctx context.Context, profileID string, p Preferences) (Preferences, error) {
	if p.Seeking != "bride" && p.Seeking != "groom" {
		return p, invalid("seeking must be bride or groom")
	}
	if p.MinAge < minAge || p.MaxAge < p.MinAge || p.MaxAge > maxAge {
		return p, invalid("ages must be between %d and %d, with min_age not above max_age", minAge, maxAge)
	}
	if len(p.Communities) > 20 {
		return p, invalid("choose at most 20 communities")
	}
	communities := []string{}
	for _, c := range p.Communities {
		c, err := clean("communities", c, 60)
		if err != nil {
			return p, err
		}
		if c != "" {
			communities = append(communities, c)
		}
	}
	engines := []string{}
	resolved, err := s.engines.Resolve(p.PreferredEngines)
	if err != nil {
		return p, invalid("%s", err)
	}
	for _, m := range resolved {
		engines = append(engines, string(m.ID()))
	}
	if err := p.Dealbreakers.Validate(); err != nil {
		return p, invalid("%s", err)
	}
	system, err := numerology.ParseSystem(string(p.NumerologySystem))
	if err != nil {
		return p, invalid("%s", err)
	}
	if _, err := s.pool.Exec(ctx, `
UPDATE partner_preferences SET seeking = $2, min_age = $3, max_age = $4, communities = $5, preferred_engines = $6,
    dealbreakers = $7, numerology_system = $8, updated_at = NOW() WHERE profile_id = $1`,
		profileID, p.Seeking, p.MinAge, p.MaxAge, communities, engines, p.Dealbreakers.WithDefaults(), string(system)); err != nil {
		return p, err
	}
	return s.Preferences(ctx, profileID)
}

// Preferences returns someone's preferences.
func (s *Service) Preferences(ctx context.Context, profileID string) (Preferences, error) {
	var p Preferences
	var engines []string
	var system string
	err := s.pool.QueryRow(ctx, `
SELECT seeking, min_age, max_age, communities, preferred_engines, dealbreakers, numerology_system
FROM partner_preferences WHERE profile_id = $1`, profileID).
		Scan(&p.Seeking, &p.MinAge, &p.MaxAge, &p.Communities, &engines, &p.Dealbreakers, &system)
	p.PreferredEngines = []matching.EngineID{}
	for _, e := range engines {
		p.PreferredEngines = append(p.PreferredEngines, matching.EngineID(e))
	}
	p.Dealbreakers, p.NumerologySystem = p.Dealbreakers.WithDefaults(), numerology.System(system)
	return p, notFound(err)
}

// Settings control the app and who sees the profile.
type Settings struct {
	Language        string `json:"language"`   // mul, en, si or ta; mul is English with some words in Tamil and Sinhala
	VisibleTo       string `json:"visible_to"` // everyone, verified or matches
	Paused          bool   `json:"paused"`     // hidden from everyone except matches
	NotifyInterests bool   `json:"notify_interests"`
	NotifyMessages  bool   `json:"notify_messages"`

	ContactFrom  string   `json:"contact_from"`  // everyone (the default) or fits: who may send me an interest request
	ShowActivity bool     `json:"show_activity"` // matches see when I was active, and I see theirs
	HiddenWords  []string `json:"hidden_words"`  // posts with these stay out of my feed
	QuietHours   bool     `json:"quiet_hours"`   // notifications make no sound from 22:00 to 7:00
	TimeZone     string   `json:"time_zone"`     // for the quiet hours; Asia/Colombo by default
}

const (
	maxHiddenWords  = 50
	maxHiddenLength = 40
)

func (in *Settings) check() error {
	switch in.ContactFrom {
	case "":
		in.ContactFrom = "everyone"
	case "everyone", "fits":
	default:
		return invalid("contact_from must be everyone or fits")
	}
	if in.TimeZone == "" {
		in.TimeZone = "Asia/Colombo"
	}
	if _, err := time.LoadLocation(in.TimeZone); err != nil || in.TimeZone == "Local" {
		return invalid("time_zone must be a name such as Asia/Colombo")
	}
	if len(in.HiddenWords) > maxHiddenWords {
		return invalid("at most %d hidden words", maxHiddenWords)
	}
	words := []string{}
	for _, w := range in.HiddenWords {
		w, err := clean("a hidden word", w, maxHiddenLength)
		if err != nil {
			return err
		}
		if w = strings.ToLower(w); w != "" && !slices.Contains(words, w) {
			words = append(words, w)
		}
	}
	in.HiddenWords = words
	return nil
}

// SaveSettings replaces someone's settings.
func (s *Service) SaveSettings(ctx context.Context, profileID string, in Settings) (Settings, error) {
	switch in.Language {
	case "mul", "en", "si", "ta":
	default:
		return in, invalid("language must be mul, en, si or ta")
	}
	switch in.VisibleTo {
	case "everyone", "verified", "matches":
	default:
		return in, invalid("visible_to must be everyone, verified or matches")
	}
	if err := in.check(); err != nil {
		return in, err
	}
	// A profile hidden by a moderator stays hidden.
	tag, err := s.pool.Exec(ctx, `
WITH p AS (
    UPDATE profiles SET status = CASE WHEN status = 'hidden' THEN status WHEN $4 THEN 'paused' ELSE 'active' END WHERE id = $1)
UPDATE settings SET language = $2, visible_to = $3, notify_interests = $5, notify_messages = $6,
    contact_from = $7, show_activity = $8, hidden_words = $9, quiet_hours = $10, time_zone = $11, updated_at = NOW()
WHERE profile_id = $1`, profileID, in.Language, in.VisibleTo, in.Paused, in.NotifyInterests, in.NotifyMessages,
		in.ContactFrom, in.ShowActivity, in.HiddenWords, in.QuietHours, in.TimeZone)
	if err != nil {
		return in, err
	}
	if tag.RowsAffected() == 0 {
		return in, errors.New("profile has no settings row")
	}
	return s.Settings(ctx, profileID)
}

// Settings returns someone's settings.
func (s *Service) Settings(ctx context.Context, profileID string) (Settings, error) {
	var out Settings
	err := s.pool.QueryRow(ctx, `
SELECT s.language, s.visible_to, p.status = 'paused', s.notify_interests, s.notify_messages,
       s.contact_from, s.show_activity, s.hidden_words, s.quiet_hours, s.time_zone
FROM settings s JOIN profiles p ON p.id = s.profile_id WHERE s.profile_id = $1`, profileID).
		Scan(&out.Language, &out.VisibleTo, &out.Paused, &out.NotifyInterests, &out.NotifyMessages,
			&out.ContactFrom, &out.ShowActivity, &out.HiddenWords, &out.QuietHours, &out.TimeZone)
	return out, notFound(err)
}
