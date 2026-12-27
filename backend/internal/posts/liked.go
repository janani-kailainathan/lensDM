package posts

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

// Liked returns the posts the viewer reacted to, the latest reaction first.
// Only the viewer can ask for them.
func (s *Service) Liked(ctx context.Context, viewerID string, after httpx.Cursor, limit int) (List, error) {
	return s.kept(ctx, "likes", viewerID, after, limit)
}

// Saved returns the posts the viewer saved, the latest first. Only the viewer
// can ask for them.
func (s *Service) Saved(ctx context.Context, viewerID string, after httpx.Cursor, limit int) (List, error) {
	return s.kept(ctx, "saved_posts", viewerID, after, limit)
}

// kept reads the viewer's posts in a table such as likes, in the order they
// got there.
func (s *Service) kept(ctx context.Context, table, viewerID string, after httpx.Cursor, limit int) (List, error) {
	type entry struct {
		PostID string
		At     time.Time
	}
	rows, err := s.pool.Query(ctx, `
SELECT l.post_id::text, l.created_at FROM `+table+` l JOIN posts po ON po.id = l.post_id
WHERE l.profile_id = $1 AND (l.created_at, l.post_id) < ($2, $3) AND po.hidden_at IS NULL AND profile_visible($1, po.profile_id)
ORDER BY l.created_at DESC, l.post_id DESC LIMIT $4`, viewerID, after.Time, after.ID, limit+1)
	if err != nil {
		return List{}, err
	}
	entries, err := pgx.CollectRows(rows, pgx.RowToStructByPos[entry])
	if err != nil {
		return List{}, err
	}
	entries, next := httpx.CutPage(entries, limit, func(l entry) httpx.Cursor { return httpx.Cursor{Time: l.At, ID: l.PostID} })
	ids := make([]string, len(entries))
	for i, l := range entries {
		ids[i] = l.PostID
	}
	list, err := s.query(ctx, ` AND po.id = ANY($2::uuid[]) ORDER BY array_position($2::uuid[], po.id)`, viewerID, ids)
	if list == nil {
		list = []Post{}
	}
	return List{list, next}, err
}
