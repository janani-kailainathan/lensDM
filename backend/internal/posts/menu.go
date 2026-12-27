package posts

import "context"

// Save keeps a post in the viewer's own list, or takes it out.
func (s *Service) Save(ctx context.Context, viewerID, postID string, save bool) error {
	if !save { // always allowed, even if the post is no longer visible
		_, err := s.pool.Exec(ctx, `DELETE FROM saved_posts WHERE post_id = $1 AND profile_id = $2`, postID, viewerID)
		return err
	}
	tag, err := s.pool.Exec(ctx, `
INSERT INTO saved_posts (post_id, profile_id)
SELECT id, $2 FROM posts WHERE id = $1 AND hidden_at IS NULL AND profile_visible($2, profile_id)
ON CONFLICT (post_id, profile_id) DO UPDATE SET created_at = saved_posts.created_at`, postID, viewerID)
	if err == nil && tag.RowsAffected() == 0 {
		return errNotFound
	}
	return err
}

// Mute keeps someone's posts out of the viewer's feed and popular posts, or
// lets them back in. Everything else stays, and the other person isn't told.
func (s *Service) Mute(ctx context.Context, viewerID, profileID string, mute bool) error {
	if viewerID == profileID {
		return invalid("you cannot mute yourself")
	}
	if !mute {
		_, err := s.pool.Exec(ctx, `DELETE FROM muted_profiles WHERE profile_id = $1 AND muted_profile_id = $2`, viewerID, profileID)
		return err
	}
	tag, err := s.pool.Exec(ctx, `
INSERT INTO muted_profiles (profile_id, muted_profile_id)
SELECT $1, id FROM profiles WHERE id = $2 AND profile_visible($1, $2)
ON CONFLICT (profile_id, muted_profile_id) DO UPDATE SET created_at = muted_profiles.created_at`, viewerID, profileID)
	if err == nil && tag.RowsAffected() == 0 {
		return errNotFound
	}
	return err
}
