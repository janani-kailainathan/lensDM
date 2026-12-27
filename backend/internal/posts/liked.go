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
	type like struct {
		PostID string
		At     time.Time
	}
	rows, err := s.pool.Query(ctx, `
SELECT l.post_id::text, l.created_at FROM likes l JOIN posts po ON po.id = l.post_id
WHERE l.profile_id = $1 AND (l.created_at, l.post_id) < ($2, $3) AND po.hidden_at IS NULL AND profile_visible($1, po.profile_id)
ORDER BY l.created_at DESC, l.post_id DESC LIMIT $4`, viewerID, after.Time, after.ID, limit+1)
	if err != nil {
		return List{}, err
	}
	likes, err := pgx.CollectRows(rows, pgx.RowToStructByPos[like])
	if err != nil {
		return List{}, err
	}
	likes, next := httpx.CutPage(likes, limit, func(l like) httpx.Cursor { return httpx.Cursor{Time: l.At, ID: l.PostID} })
	ids := make([]string, len(likes))
	for i, l := range likes {
		ids[i] = l.PostID
	}
	list, err := s.query(ctx, ` AND po.id = ANY($2::uuid[]) ORDER BY array_position($2::uuid[], po.id)`, viewerID, ids)
	if list == nil {
		list = []Post{}
	}
	return List{list, next}, err
}
