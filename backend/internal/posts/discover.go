package posts

import (
	"context"
	"strings"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

const (
	maxQuery    = 50
	maxTags     = 12
	maxPopular  = 30
	maxCities   = 50
	tagsPattern = `#([^\s#.,;:!?()"'/\\]+)` // letters of every script, with their signs
)

// Discover is what the Discover page shows before a search.
type Discover struct {
	Tags    []string `json:"tags"`    // most used in the last 30 days, without #
	Popular []Post   `json:"popular"` // most reactions in the last 7 days
	Cities  []string `json:"cities"`  // of the people who fit, to filter by
}

// Discover returns what people do now, as far as the viewer may see it.
func (s *Service) Discover(ctx context.Context, viewerID string) (Discover, error) {
	var out Discover
	texts := func(sql string, args ...any) ([]string, error) {
		rows, err := s.pool.Query(ctx, sql, args...)
		if err != nil {
			return nil, err
		}
		return pgx.AppendRows([]string{}, rows, pgx.RowTo[string])
	}
	var err error
	// One vote per person, so nobody can push a tag alone.
	if out.Tags, err = texts(`
SELECT lower(t.m[1]) FROM posts po, regexp_matches(po.caption, $2, 'g') t(m)
WHERE po.hidden_at IS NULL AND po.created_at > NOW() - INTERVAL '30 days' AND profile_visible($1, po.profile_id)
GROUP BY 1 ORDER BY count(DISTINCT po.profile_id) DESC, max(po.created_at) DESC, 1 LIMIT $3`, viewerID, tagsPattern, maxTags); err != nil {
		return out, err
	}
	if out.Cities, err = texts(`
SELECT min(trim(d.city)) FROM profile_details d
WHERE trim(d.city) <> '' AND fits_preferences($1, d.profile_id) AND profile_visible($1, d.profile_id)
GROUP BY lower(trim(d.city)) ORDER BY count(*) DESC, 1 LIMIT $2`, viewerID, maxCities); err != nil {
		return out, err
	}
	out.Popular, err = s.query(ctx, wanted+` AND po.hidden_at IS NULL AND po.profile_id <> $1 AND po.created_at > NOW() - INTERVAL '30 days'
ORDER BY (SELECT count(*) FROM likes l WHERE l.post_id = po.id AND l.created_at > NOW() - INTERVAL '7 days') DESC, po.created_at DESC, po.id DESC
LIMIT $2`, viewerID, maxPopular)
	if out.Popular == nil {
		out.Popular = []Post{}
	}
	return out, err
}

// Search returns posts with this text in the caption, or by the person with
// this username, newest first. #word finds that tag only.
func (s *Service) Search(ctx context.Context, viewerID, q string, after httpx.Cursor, limit int) (List, error) {
	q = strings.TrimSpace(q)
	if q == "" || utf8.RuneCountInString(q) > maxQuery || !utf8.ValidString(q) || strings.ContainsRune(q, 0) {
		return List{}, invalid("q must have 1 to %d characters", maxQuery)
	}
	where, args := ` AND (strpos(lower(po.caption), lower($5)) > 0 OR p.handle IN (lower($5), lower($5) || '.lens'))`, []any{viewerID, after.Time, after.ID, limit + 1, strings.TrimPrefix(q, "@")}
	if tag, ok := strings.CutPrefix(q, "#"); ok {
		where = ` AND EXISTS (SELECT 1 FROM regexp_matches(po.caption, $6, 'g') t(m) WHERE lower(t.m[1]) = lower($5))`
		args[4] = tag
		args = append(args, tagsPattern)
	}
	list, err := s.query(ctx, where+` AND po.hidden_at IS NULL AND (po.created_at, po.id) < ($2, $3) ORDER BY po.created_at DESC, po.id DESC LIMIT $4`, args...)
	return page(list, limit), err
}
