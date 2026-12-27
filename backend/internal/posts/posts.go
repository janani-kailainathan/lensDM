// Package posts holds photo posts, the feed, reactions and follows.
package posts

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/adminlog"
	"lensdm/internal/httpx"
	"lensdm/internal/storage"
)

const (
	maxPhotos  = 10
	maxCaption = 500

	// Limits in any 24 hours. New people get less, because impostors and
	// spammers start unverified.
	postsPerDay               = 20
	postsPerDayUnverified     = 3
	reactionsPerDay           = 1000
	reactionsPerDayUnverified = 100
)

var (
	errNotFound = errors.New("not found")
	errLimit    = errors.New("daily limit reached; try again tomorrow")
)

type invalidError string

func (e invalidError) Error() string { return string(e) }

func invalid(format string, args ...any) error { return invalidError(fmt.Sprintf(format, args...)) }

// Service implements the package.
type Service struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	logger  *slog.Logger
}

// New returns a Service.
func New(pool *pgxpool.Pool, uploads *storage.Uploads, logger *slog.Logger) *Service {
	return &Service{pool, uploads, logger}
}

// Input is a new post.
type Input struct {
	Caption       string       `json:"caption"`
	Photos        []InputPhoto `json:"photos"`
	AudioUploadID string       `json:"audio_upload_id"` // optional
}

// InputPhoto is one uploaded photo and its size in pixels, so others can lay
// out the post before the photo has loaded.
type InputPhoto struct {
	UploadID string `json:"upload_id"`
	Width    int    `json:"width"`
	Height   int    `json:"height"`
}

// Post is a post as the person asking sees it.
type Post struct {
	ID            string    `json:"id"`
	Author        Author    `json:"author"`
	Caption       string    `json:"caption"`
	Photos        []Photo   `json:"photos"`
	AudioURL      *string   `json:"audio_url"`
	ReactionCount int       `json:"reaction_count"`
	MyReaction    *string   `json:"my_reaction"`
	Saved         bool      `json:"saved"`  // by the person asking
	Hidden        bool      `json:"hidden"` // by a moderator; only the author still sees it
	CreatedAt     time.Time `json:"created_at"`
}

// Author is who made a post.
type Author struct {
	ID        string  `json:"id"`
	Handle    string  `json:"handle"`
	FirstName string  `json:"first_name"`
	Verified  bool    `json:"verified"`
	PhotoURL  *string `json:"photo_url"`
	Followed  bool    `json:"followed"` // by the person asking
	Fits      bool    `json:"fits"`     // the preferences of the person asking
}

// Photo is one photo of a post.
type Photo struct {
	URL    string `json:"url"`
	Width  int    `json:"width"`
	Height int    `json:"height"`
}

// List is a page of posts, newest first.
type List struct {
	Posts      []Post  `json:"posts"`
	NextCursor *string `json:"next_cursor"` // null at the end
}

// Create publishes a post.
func (s *Service) Create(ctx context.Context, accountID, profileID string, in Input) (Post, error) {
	in.Caption = strings.TrimSpace(in.Caption)
	if utf8.RuneCountInString(in.Caption) > maxCaption || strings.ContainsRune(in.Caption, 0) {
		return Post{}, invalid("caption must be at most %d characters", maxCaption)
	}
	if len(in.Photos) < 1 || len(in.Photos) > maxPhotos {
		return Post{}, invalid("a post needs 1 to %d photos", maxPhotos)
	}
	for _, p := range in.Photos {
		if p.Width < 1 || p.Height < 1 || p.Width > 10000 || p.Height > 10000 {
			return Post{}, invalid("width and height must be between 1 and 10000 pixels")
		}
	}
	for _, p := range in.Photos {
		if err := s.uploads.Check(ctx, accountID, p.UploadID, storage.PostPhoto); err != nil {
			return Post{}, err
		}
	}
	if in.AudioUploadID != "" {
		if err := s.uploads.Check(ctx, accountID, in.AudioUploadID, storage.PostAudio); err != nil {
			return Post{}, err
		}
	}

	var id string
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := checkLimit(ctx, tx, profileID, "posts", postsPerDay, postsPerDayUnverified); err != nil {
			return err
		}
		var audio *string
		if in.AudioUploadID != "" {
			key, err := s.uploads.Attach(ctx, tx, accountID, in.AudioUploadID)
			if err != nil {
				return err
			}
			audio = &key
		}
		if err := tx.QueryRow(ctx, `INSERT INTO posts (profile_id, caption, audio_key) VALUES ($1, $2, $3) RETURNING id::text`,
			profileID, in.Caption, audio).Scan(&id); err != nil {
			return err
		}
		for i, p := range in.Photos {
			key, err := s.uploads.Attach(ctx, tx, accountID, p.UploadID)
			if err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `INSERT INTO post_media (post_id, position, object_key, width, height) VALUES ($1, $2, $3, $4, $5)`,
				id, i, key, p.Width, p.Height); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return Post{}, err
	}
	return s.Get(ctx, profileID, id)
}

// checkLimit locks the profile, so requests at the same moment count each other.
func checkLimit(ctx context.Context, tx pgx.Tx, profileID, table string, verified, unverified int) error {
	limit := unverified
	var ok bool
	if err := tx.QueryRow(ctx, `SELECT pe.verified_at IS NOT NULL FROM profiles p JOIN people pe ON pe.id = p.person_id
WHERE p.id = $1 FOR UPDATE OF p`, profileID).Scan(&ok); err != nil {
		return err
	}
	if ok {
		limit = verified
	}
	var n int
	if err := tx.QueryRow(ctx, `SELECT count(*) FROM `+table+` WHERE profile_id = $1 AND created_at > NOW() - INTERVAL '1 day'`, profileID).Scan(&n); err != nil {
		return err
	}
	if n >= limit {
		return errLimit
	}
	return nil
}

// selectSQL reads posts for the viewer $1, leaving out what they may not see.
const selectSQL = `
SELECT po.id::text, po.caption, po.audio_key, po.hidden_at IS NOT NULL, po.created_at,
       p.id::text, p.handle, p.first_name, pe.verified_at IS NOT NULL,
       (SELECT object_key FROM profile_photos WHERE profile_id = p.id AND status = 'approved' ORDER BY position LIMIT 1),
       EXISTS (SELECT 1 FROM follows WHERE follower_profile_id = $1 AND followed_profile_id = p.id),
       fits_preferences($1, p.id),
       (SELECT json_agg(json_build_object('url', object_key, 'width', width, 'height', height) ORDER BY position) FROM post_media WHERE post_id = po.id),
       (SELECT count(*) FROM likes WHERE post_id = po.id),
       (SELECT reaction FROM likes WHERE post_id = po.id AND profile_id = $1),
       EXISTS (SELECT 1 FROM saved_posts WHERE post_id = po.id AND profile_id = $1)
FROM posts po JOIN profiles p ON p.id = po.profile_id JOIN people pe ON pe.id = p.person_id
WHERE (po.hidden_at IS NULL OR po.profile_id = $1) AND profile_visible($1, po.profile_id)`

func (s *Service) query(ctx context.Context, where string, args ...any) ([]Post, error) {
	rows, err := s.pool.Query(ctx, selectSQL+where, args...)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (Post, error) {
		var p Post
		err := row.Scan(&p.ID, &p.Caption, &p.AudioURL, &p.Hidden, &p.CreatedAt,
			&p.Author.ID, &p.Author.Handle, &p.Author.FirstName, &p.Author.Verified, &p.Author.PhotoURL, &p.Author.Followed, &p.Author.Fits,
			&p.Photos, &p.ReactionCount, &p.MyReaction, &p.Saved)
		p.CreatedAt = p.CreatedAt.UTC()
		for i := range p.Photos {
			p.Photos[i].URL = s.uploads.PublicURL(p.Photos[i].URL)
		}
		for _, key := range []*string{p.AudioURL, p.Author.PhotoURL} {
			if key != nil {
				*key = s.uploads.PublicURL(*key)
			}
		}
		return p, err
	})
}

// Get returns one post.
func (s *Service) Get(ctx context.Context, viewerID, id string) (Post, error) {
	list, err := s.query(ctx, ` AND po.id = $2`, viewerID, id)
	if err != nil {
		return Post{}, err
	}
	if len(list) == 0 {
		return Post{}, errNotFound
	}
	return list[0], nil
}

// wanted leaves out the people and words the viewer $1 doesn't want to see.
const wanted = ` AND NOT EXISTS (SELECT 1 FROM muted_profiles WHERE profile_id = $1 AND muted_profile_id = po.profile_id)
AND (po.profile_id = $1 OR NOT EXISTS (SELECT 1 FROM settings st, unnest(st.hidden_words) w WHERE st.profile_id = $1 AND strpos(lower(po.caption), w) > 0))`

// Feed returns everyone's posts, newest first.
func (s *Service) Feed(ctx context.Context, viewerID string, after httpx.Cursor, limit int) (List, error) {
	list, err := s.query(ctx, wanted+` AND po.hidden_at IS NULL AND (po.created_at, po.id) < ($2, $3) ORDER BY po.created_at DESC, po.id DESC LIMIT $4`,
		viewerID, after.Time, after.ID, limit+1)
	return page(list, limit), err
}

// ByProfile returns one person's posts, newest first.
func (s *Service) ByProfile(ctx context.Context, viewerID, profileID string, after httpx.Cursor, limit int) (List, error) {
	var visible bool
	if err := s.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM profiles WHERE id = $2) AND profile_visible($1, $2)`, viewerID, profileID).Scan(&visible); err != nil {
		return List{}, err
	}
	if !visible {
		return List{}, errNotFound
	}
	list, err := s.query(ctx, ` AND po.profile_id = $5 AND (po.created_at, po.id) < ($2, $3) ORDER BY po.created_at DESC, po.id DESC LIMIT $4`,
		viewerID, after.Time, after.ID, limit+1, profileID)
	return page(list, limit), err
}

func page(list []Post, limit int) List {
	list, next := httpx.CutPage(list, limit, func(p Post) httpx.Cursor { return httpx.Cursor{Time: p.CreatedAt, ID: p.ID} })
	return List{list, next}
}

// Delete removes someone's own post and its files.
func (s *Service) Delete(ctx context.Context, profileID, id string) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var keys []string
		err := tx.QueryRow(ctx, `
SELECT ARRAY(SELECT object_key FROM post_media WHERE post_id = po.id) || array_remove(ARRAY[audio_key], NULL)
FROM posts po WHERE id = $1 AND profile_id = $2 FOR UPDATE`, id, profileID).Scan(&keys)
		if errors.Is(err, pgx.ErrNoRows) {
			return errNotFound
		}
		if err != nil {
			return err
		}
		for _, key := range keys {
			if err := s.uploads.Detach(ctx, tx, storage.Media, key); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `DELETE FROM posts WHERE id = $1`, id)
		return err
	})
}

// Reactions says how a post is doing after someone reacted.
type Reactions struct {
	ReactionCount int     `json:"reaction_count"`
	MyReaction    *string `json:"my_reaction"`
}

// React sets the viewer's reaction, or removes it if reaction is empty.
func (s *Service) React(ctx context.Context, viewerID, postID, reaction string) (Reactions, error) {
	switch reaction {
	case "", "love", "haha", "wow", "clap", "aww":
	default:
		return Reactions{}, invalid("reaction must be love, haha, wow, clap or aww")
	}
	var out Reactions
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if reaction == "" { // always allowed, even if the post is no longer visible
			if _, err := tx.Exec(ctx, `DELETE FROM likes WHERE post_id = $1 AND profile_id = $2`, postID, viewerID); err != nil {
				return err
			}
		} else {
			err := tx.QueryRow(ctx, `SELECT 1 FROM posts WHERE id = $1 AND hidden_at IS NULL AND profile_visible($2, profile_id) FOR KEY SHARE`,
				postID, viewerID).Scan(new(int))
			if errors.Is(err, pgx.ErrNoRows) {
				return errNotFound
			}
			if err != nil {
				return err
			}
			// Changing a reaction does not count as a new one.
			tag, err := tx.Exec(ctx, `UPDATE likes SET reaction = $3 WHERE post_id = $1 AND profile_id = $2`, postID, viewerID, reaction)
			if err != nil {
				return err
			}
			if tag.RowsAffected() == 0 {
				if err := checkLimit(ctx, tx, viewerID, "likes", reactionsPerDay, reactionsPerDayUnverified); err != nil {
					return err
				}
				if _, err := tx.Exec(ctx, `INSERT INTO likes (post_id, profile_id, reaction) VALUES ($1, $2, $3)
ON CONFLICT (post_id, profile_id) DO UPDATE SET reaction = EXCLUDED.reaction`, postID, viewerID, reaction); err != nil {
					return err
				}
			}
			out.MyReaction = &reaction
		}
		return tx.QueryRow(ctx, `SELECT count(*) FROM likes WHERE post_id = $1`, postID).Scan(&out.ReactionCount)
	})
	return out, err
}

// Following says whether the viewer follows someone.
type Following struct {
	Followed  bool `json:"followed"`
	Followers int  `json:"followers"`
}

// Follow starts or stops following someone.
func (s *Service) Follow(ctx context.Context, viewerID, profileID string, follow bool) (Following, error) {
	if viewerID == profileID {
		return Following{}, invalid("you cannot follow yourself")
	}
	if follow {
		tag, err := s.pool.Exec(ctx, `
INSERT INTO follows (follower_profile_id, followed_profile_id)
SELECT $1, id FROM profiles WHERE id = $2 AND profile_visible($1, $2)
ON CONFLICT (follower_profile_id, followed_profile_id) DO UPDATE SET created_at = follows.created_at`, viewerID, profileID)
		if err != nil {
			return Following{}, err
		}
		if tag.RowsAffected() == 0 {
			return Following{}, errNotFound
		}
	} else if _, err := s.pool.Exec(ctx, `DELETE FROM follows WHERE follower_profile_id = $1 AND followed_profile_id = $2`, viewerID, profileID); err != nil {
		return Following{}, err
	}
	out := Following{Followed: follow}
	err := s.pool.QueryRow(ctx, `SELECT count(*) FROM follows WHERE followed_profile_id = $1`, profileID).Scan(&out.Followers)
	return out, err
}

// ForReview is a post on the admin website.
type ForReview struct {
	ID, AccountID, FirstName, Handle, Caption, AudioURL string
	Verified, Hidden                                    bool
	CreatedAt                                           time.Time
	Photos                                              []string
}

// Recent returns the newest posts for an administrator, of everyone or of one
// account.
func (s *Service) Recent(ctx context.Context, accountID string) ([]ForReview, error) {
	rows, err := s.pool.Query(ctx, `
SELECT po.id::text, m.account_id::text, p.first_name, p.handle, po.caption, COALESCE(po.audio_key, ''),
       pe.verified_at IS NOT NULL, po.hidden_at IS NOT NULL, po.created_at,
       ARRAY(SELECT object_key FROM post_media WHERE post_id = po.id ORDER BY position)
FROM posts po JOIN profiles p ON p.id = po.profile_id JOIN people pe ON pe.id = p.person_id
JOIN profile_members m ON m.profile_id = p.id AND m.role = 'self'
WHERE $1 = '' OR m.account_id::text = $1
ORDER BY po.created_at DESC, po.id DESC LIMIT 50`, accountID)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, pgx.RowToStructByPos[ForReview])
	for i := range out {
		for j, key := range out[i].Photos {
			out[i].Photos[j] = s.uploads.PublicURL(key)
		}
		if out[i].AudioURL != "" {
			out[i].AudioURL = s.uploads.PublicURL(out[i].AudioURL)
		}
	}
	return out, err
}

// SetHidden hides a post from everyone but its author, or shows it again.
func (s *Service) SetHidden(ctx context.Context, admin, id string, hidden bool) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var profileID string
		err := tx.QueryRow(ctx, `UPDATE posts SET hidden_at = CASE WHEN $2 THEN NOW() END
WHERE id = $1 AND (hidden_at IS NOT NULL) <> $2 RETURNING profile_id::text`, id, hidden).Scan(&profileID)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // already so, or deleted by its author
		}
		if err != nil {
			return err
		}
		action := "show_post"
		if hidden {
			action = "hide_post"
		}
		return adminlog.Record(ctx, tx, admin, action, "profile", profileID, map[string]any{"post": id})
	})
}
