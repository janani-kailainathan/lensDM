package profile

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/astrology"
	"lensdm/internal/matching"
)

var (
	errMyBirth    = errors.New("add your birth details first")
	errTheirBirth = errors.New("this person has not added their birth details")
	errPrivate    = errors.New("this person's charts are private")
)

// TheirHoroscope is someone else's charts.
type TheirHoroscope struct {
	Charts     astrology.Charts `json:"charts"`
	ComputedAt time.Time        `json:"computed_at"`
}

func (s *Service) mayView(ctx context.Context, viewerID, id string) (profile, charts bool, err error) {
	err = s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM profiles WHERE id = $2) AND profile_visible($1, $2), horoscope_visible($1, $2)`,
		viewerID, id).Scan(&profile, &charts)
	return profile, charts, err
}

// ViewHoroscope returns someone's charts, if their settings allow it.
func (s *Service) ViewHoroscope(ctx context.Context, viewerID, id string) (TheirHoroscope, error) {
	visible, charts, err := s.mayView(ctx, viewerID, id)
	switch {
	case err != nil:
		return TheirHoroscope{}, err
	case !visible:
		return TheirHoroscope{}, errNotFound
	case !charts:
		return TheirHoroscope{}, errPrivate
	}
	h, err := s.Horoscope(ctx, id)
	return TheirHoroscope{h.Charts, h.ComputedAt}, err
}

// Compatibility compares someone with the viewer. Scores and factors are for
// everyone who sees the profile. The details would reveal the time of birth, so
// they follow the same setting as the charts.
func (s *Service) Compatibility(ctx context.Context, viewerID, id string) (matching.MatchReport, error) {
	if viewerID == id {
		return matching.MatchReport{}, invalid("choose someone else")
	}
	visible, details, err := s.mayView(ctx, viewerID, id)
	if err != nil {
		return matching.MatchReport{}, err
	}
	if !visible {
		return matching.MatchReport{}, errNotFound
	}
	me, err := s.matchProfile(ctx, viewerID)
	if errors.Is(err, errNotFound) {
		err = errMyBirth
	}
	if err != nil {
		return matching.MatchReport{}, err
	}
	them, err := s.matchProfile(ctx, id)
	if errors.Is(err, errNotFound) {
		err = errTheirBirth
	}
	if err != nil {
		return matching.MatchReport{}, err
	}
	prefs, err := s.Preferences(ctx, viewerID)
	if err != nil {
		return matching.MatchReport{}, err
	}
	opts := matching.DefaultMatchOptions()
	opts.Dealbreakers, opts.NumerologySystem = prefs.Dealbreakers, prefs.NumerologySystem
	report, err := s.compat.Evaluate(ctx, me, them, prefs.PreferredEngines, opts)
	if !details {
		for i := range report.Results {
			report.Results[i].Details = nil
		}
	}
	return report, err
}

func (s *Service) matchProfile(ctx context.Context, id string) (matching.UserProfile, error) {
	h, err := s.Horoscope(ctx, id)
	if err != nil {
		return matching.UserProfile{}, err
	}
	var gender string
	err = s.pool.QueryRow(ctx, `SELECT gender FROM profile_details WHERE profile_id = $1`, id).Scan(&gender)
	return matching.UserProfile{UserID: id, Gender: matching.Gender(gender), Charts: h.Charts}, err
}

// Card is a person in a list.
type Card struct {
	ID        string  `json:"id"`
	Handle    string  `json:"handle"`
	FirstName string  `json:"first_name"`
	LastName  *string `json:"last_name"` // null until the two people match
	Verified  bool    `json:"verified"`
	Age       int     `json:"age"`
	City      string  `json:"city"`
	Job       string  `json:"job"`
	PhotoURL  *string `json:"photo_url"`
}

// Cards returns people by ID. The caller must have checked that the viewer may
// see them.
func (s *Service) Cards(ctx context.Context, viewerID string, ids []string) (map[string]Card, error) {
	rows, err := s.pool.Query(ctx, `
SELECT p.id::text, p.handle, p.first_name,
       CASE WHEN EXISTS (SELECT 1 FROM matches m WHERE m.ended_at IS NULL
           AND m.profile_a_id = LEAST(p.id, $1) AND m.profile_b_id = GREATEST(p.id, $1)) THEN p.last_name END,
       pe.verified_at IS NOT NULL, p.date_of_birth, d.city, d.job,
       (SELECT object_key FROM profile_photos WHERE profile_id = p.id AND status = 'approved' ORDER BY position LIMIT 1)
FROM profiles p JOIN people pe ON pe.id = p.person_id JOIN profile_details d ON d.profile_id = p.id
WHERE p.id = ANY ($2::uuid[])`, viewerID, ids)
	if err != nil {
		return nil, err
	}
	out := map[string]Card{}
	list, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Card, error) {
		var c Card
		var born time.Time
		err := row.Scan(&c.ID, &c.Handle, &c.FirstName, &c.LastName, &c.Verified, &born, &c.City, &c.Job, &c.PhotoURL)
		c.Age = ageOn(born, s.now())
		if c.PhotoURL != nil {
			*c.PhotoURL = s.uploads.PublicURL(*c.PhotoURL)
		}
		return c, err
	})
	for _, c := range list {
		out[c.ID] = c
	}
	return out, err
}
