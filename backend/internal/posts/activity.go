package posts

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

// Activity is a new follower, or the reactions to one of the viewer's posts.
type Activity struct {
	Type      string        `json:"type"`     // follow or reaction
	Person    Author        `json:"person"`   // who followed, or reacted last
	Others    int           `json:"others"`   // more people who reacted to the post
	Reaction  *string       `json:"reaction"` // the last one
	Post      *ActivityPost `json:"post"`     // null for a follow
	New       bool          `json:"new"`      // since the viewer last looked
	CreatedAt time.Time     `json:"created_at"`

	id string
}

// ActivityPost is enough of a post to show which one it is.
type ActivityPost struct {
	ID       string `json:"id"`
	PhotoURL string `json:"photo_url"`
}

// ActivityList is a page of activity, newest first.
type ActivityList struct {
	Activity   []Activity `json:"activity"`
	New        int        `json:"new"` // on all pages
	NextCursor *string    `json:"next_cursor"`
}

// eventsSQL has one row per follower and one per post with reactions, only
// from people the viewer $1 may see.
const eventsSQL = `
WITH events AS (
    SELECT follower_profile_id AS id, follower_profile_id AS actor, NULL::uuid AS post_id, NULL::text AS reaction, 0 AS others, created_at
    FROM follows WHERE followed_profile_id = $1 AND profile_visible($1, follower_profile_id)
    UNION ALL
    (SELECT DISTINCT ON (po.id) po.id, l.profile_id, po.id, l.reaction, (count(*) OVER (PARTITION BY po.id) - 1)::int, l.created_at
     FROM posts po JOIN likes l ON l.post_id = po.id
     WHERE po.profile_id = $1 AND l.profile_id <> $1 AND profile_visible($1, l.profile_id)
     ORDER BY po.id, l.created_at DESC, l.profile_id)
)`

// Activity returns new followers and reactions.
func (s *Service) Activity(ctx context.Context, viewerID string, after httpx.Cursor, limit int) (ActivityList, error) {
	out := ActivityList{}
	if err := s.pool.QueryRow(ctx, eventsSQL+`
SELECT count(*) FROM events WHERE created_at > (SELECT activity_seen_at FROM profiles WHERE id = $1)`, viewerID).Scan(&out.New); err != nil {
		return out, err
	}
	rows, err := s.pool.Query(ctx, eventsSQL+`
SELECT e.id::text, e.post_id::text, e.reaction, e.others, e.created_at, e.created_at > me.activity_seen_at,
       p.id::text, p.handle, p.first_name, pe.verified_at IS NOT NULL,
       (SELECT object_key FROM profile_photos WHERE profile_id = p.id AND status = 'approved' ORDER BY position LIMIT 1),
       EXISTS (SELECT 1 FROM follows WHERE follower_profile_id = $1 AND followed_profile_id = p.id),
       fits_preferences($1, p.id),
       COALESCE((SELECT object_key FROM post_media WHERE post_id = e.post_id ORDER BY position LIMIT 1), '')
FROM events e JOIN profiles p ON p.id = e.actor JOIN people pe ON pe.id = p.person_id JOIN profiles me ON me.id = $1
WHERE (e.created_at, e.id) < ($2, $3) ORDER BY e.created_at DESC, e.id DESC LIMIT $4`, viewerID, after.Time, after.ID, limit+1)
	if err != nil {
		return out, err
	}
	list, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Activity, error) {
		a := Activity{Type: "follow"}
		var postID *string
		var photo string
		err := row.Scan(&a.id, &postID, &a.Reaction, &a.Others, &a.CreatedAt, &a.New,
			&a.Person.ID, &a.Person.Handle, &a.Person.FirstName, &a.Person.Verified, &a.Person.PhotoURL, &a.Person.Followed, &a.Person.Fits, &photo)
		a.CreatedAt = a.CreatedAt.UTC()
		if a.Person.PhotoURL != nil {
			*a.Person.PhotoURL = s.uploads.PublicURL(*a.Person.PhotoURL)
		}
		if postID != nil {
			a.Type, a.Post = "reaction", &ActivityPost{*postID, s.uploads.PublicURL(photo)}
		}
		return a, err
	})
	out.Activity, out.NextCursor = httpx.CutPage(list, limit, func(a Activity) httpx.Cursor { return httpx.Cursor{Time: a.CreatedAt, ID: a.id} })
	return out, err
}

// SeenActivity marks everything up to a moment as seen: the newest activity on
// the viewer's screen, so that nothing that came later is missed.
func (s *Service) SeenActivity(ctx context.Context, viewerID string, until time.Time) error {
	_, err := s.pool.Exec(ctx, `UPDATE profiles SET activity_seen_at = GREATEST(activity_seen_at, LEAST($2, NOW())) WHERE id = $1`, viewerID, until)
	return err
}
