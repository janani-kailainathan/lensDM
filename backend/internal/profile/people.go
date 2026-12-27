package profile

import (
	"context"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

// PeopleFilter narrows down People. Empty fields don't.
type PeopleFilter struct {
	Query          string // in the username or first name
	MinAge, MaxAge int
	City           string
	Community      string
}

// PeopleList is a page of people.
type PeopleList struct {
	People     []Card  `json:"people"`
	NextCursor *string `json:"next_cursor"` // null at the end, and always for a search
}

const maxQuery = 50

func peopleFilter(r *http.Request) (PeopleFilter, error) {
	q := r.URL.Query()
	f := PeopleFilter{Query: strings.TrimSpace(q.Get("q")), City: strings.TrimSpace(q.Get("city")), Community: strings.TrimSpace(q.Get("community")), MinAge: minAge, MaxAge: maxAge}
	for name, age := range map[string]*int{"min_age": &f.MinAge, "max_age": &f.MaxAge} {
		if raw := q.Get(name); raw != "" {
			n, err := strconv.Atoi(raw)
			if err != nil || n < minAge || n > maxAge {
				return f, invalid("%s must be between %d and %d", name, minAge, maxAge)
			}
			*age = n
		}
	}
	for _, text := range []string{f.Query, f.City, f.Community} {
		if utf8.RuneCountInString(text) > maxQuery || !utf8.ValidString(text) || strings.ContainsRune(text, 0) {
			return f, invalid("q, city and community must be at most %d characters", maxQuery)
		}
	}
	return f, nil
}

// People lists people the viewer may see. Without a query: those who fit the
// viewer's preferences, newest first, without matches and people they declined.
// With one: anyone with that username or first name, the closest first. Last
// names are never searched, because only matches see them.
func (s *Service) People(ctx context.Context, viewerID string, f PeopleFilter, after httpx.Cursor, limit int) (PeopleList, error) {
	where, order := `fits_preferences($1, p.id)
  AND (p.created_at, p.id) < ($7, $8)
  AND NOT EXISTS (SELECT 1 FROM matches m WHERE m.ended_at IS NULL
      AND m.profile_a_id = LEAST(p.id, $1) AND m.profile_b_id = GREATEST(p.id, $1))
  AND NOT EXISTS (SELECT 1 FROM interests i WHERE i.from_profile_id = p.id AND i.to_profile_id = $1 AND i.status = 'declined')
  AND $6 = ''`, `p.created_at DESC, p.id DESC`
	if f.Query != "" {
		// Without the ending, or a search for lens would find everyone.
		const name = `regexp_replace(p.handle, '[.]lens$', '')`
		where = `p.id <> $1 AND $7::timestamptz IS NOT NULL AND $8::uuid IS NOT NULL
  AND (strpos(` + name + `, lower($6)) > 0 OR starts_with(p.handle, lower($6)) OR strpos(lower(p.first_name), lower($6)) > 0)`
		order = `lower($6) IN (p.handle, ` + name + `) DESC, starts_with(p.handle, lower($6)) OR starts_with(lower(p.first_name), lower($6)) DESC, p.created_at DESC, p.id DESC`
	}
	type found struct {
		id string
		at time.Time
	}
	rows, err := s.pool.Query(ctx, `
SELECT p.id::text, p.created_at
FROM profiles p JOIN profile_details d ON d.profile_id = p.id
WHERE date_part('year', age((NOW() AT TIME ZONE 'Asia/Colombo')::date, p.date_of_birth)) BETWEEN $2 AND $3
  AND ($4 = '' OR lower(trim(d.city)) = lower($4)) AND ($5 = '' OR lower(d.community) = lower($5))
  AND profile_visible($1, p.id) AND `+where+`
ORDER BY `+order+` LIMIT $9`, viewerID, f.MinAge, f.MaxAge, f.City, f.Community, strings.TrimPrefix(f.Query, "@"), after.Time, after.ID, limit+1)
	if err != nil {
		return PeopleList{}, err
	}
	list, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (found, error) {
		var p found
		return p, row.Scan(&p.id, &p.at)
	})
	if err != nil {
		return PeopleList{}, err
	}
	list, next := httpx.CutPage(list, limit, func(p found) httpx.Cursor { return httpx.Cursor{Time: p.at, ID: p.id} })
	if f.Query != "" {
		next = nil
	}
	ids := make([]string, len(list))
	for i, p := range list {
		ids[i] = p.id
	}
	cards, err := s.Cards(ctx, viewerID, ids)
	out := PeopleList{People: []Card{}, NextCursor: next}
	for _, id := range ids {
		if card, ok := cards[id]; ok { // not deleted just now
			out.People = append(out.People, card)
		}
	}
	return out, err
}
