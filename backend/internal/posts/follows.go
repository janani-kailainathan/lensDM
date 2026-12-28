package posts

import (
	"context"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

// FollowList is a page of people, the latest follow first.
type FollowList struct {
	People     []Author `json:"people"`
	NextCursor *string  `json:"next_cursor"`
}

// Followers returns who follows the viewer. Only the viewer can ask for them:
// whom someone follows says a lot in an app for marriages.
func (s *Service) Followers(ctx context.Context, viewerID, q string, after httpx.Cursor, limit int) (FollowList, error) {
	return s.follows(ctx, "follower_profile_id", "followed_profile_id", viewerID, q, after, limit)
}

// Followed returns whom the viewer follows. Only the viewer can ask for them.
func (s *Service) Followed(ctx context.Context, viewerID, q string, after httpx.Cursor, limit int) (FollowList, error) {
	return s.follows(ctx, "followed_profile_id", "follower_profile_id", viewerID, q, after, limit)
}

// follows lists the people in the column them, where the viewer is in the
// column me. A query narrows them down by username or first name.
func (s *Service) follows(ctx context.Context, them, me, viewerID, q string, after httpx.Cursor, limit int) (FollowList, error) {
	q = strings.TrimSpace(q)
	if utf8.RuneCountInString(q) > maxQuery || !utf8.ValidString(q) || strings.ContainsRune(q, 0) {
		return FollowList{}, invalid("q must have at most %d characters", maxQuery)
	}
	type entry struct {
		person Author
		at     time.Time
	}
	rows, err := s.pool.Query(ctx, `
SELECT p.id::text, p.handle, p.first_name, pe.verified_at IS NOT NULL,
       (SELECT object_key FROM profile_photos WHERE profile_id = p.id AND status = 'approved' ORDER BY position LIMIT 1),
       EXISTS (SELECT 1 FROM follows WHERE follower_profile_id = $1 AND followed_profile_id = p.id),
       fits_preferences($1, p.id), f.created_at
FROM follows f JOIN profiles p ON p.id = f.`+them+` JOIN people pe ON pe.id = p.person_id
WHERE f.`+me+` = $1 AND (f.created_at, p.id) < ($2, $3) AND profile_visible($1, p.id)
  -- Without the ending, or a search for lens would find everyone.
  AND (strpos(regexp_replace(p.handle, '[.]lens$', ''), lower($5)) > 0 OR starts_with(p.handle, lower($5)) OR strpos(lower(p.first_name), lower($5)) > 0)
ORDER BY f.created_at DESC, p.id DESC LIMIT $4`, viewerID, after.Time, after.ID, limit+1, strings.TrimPrefix(q, "@"))
	if err != nil {
		return FollowList{}, err
	}
	list, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (e entry, err error) {
		p := &e.person
		err = row.Scan(&p.ID, &p.Handle, &p.FirstName, &p.Verified, &p.PhotoURL, &p.Followed, &p.Fits, &e.at)
		if p.PhotoURL != nil {
			*p.PhotoURL = s.uploads.PublicURL(*p.PhotoURL)
		}
		return e, err
	})
	if err != nil {
		return FollowList{}, err
	}
	list, next := httpx.CutPage(list, limit, func(e entry) httpx.Cursor { return httpx.Cursor{Time: e.at, ID: e.person.ID} })
	out := FollowList{People: make([]Author, len(list)), NextCursor: next}
	for i, e := range list {
		out.People[i] = e.person
	}
	return out, nil
}
