// Package feed serves the For-You feed (pgvector cosine similarity) and post
// creation. Trending fallback results are cached in process RAM.
package feed

import (
	"context"
	"errors"
	"fmt"
	"math"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
	gocache "github.com/patrickmn/go-cache"
	"golang.org/x/sync/singleflight"

	"lensdm/internal/database"
)

const (
	// EmbeddingDims must match vector(3) in migrations.sql.
	EmbeddingDims = 3
	// DefaultPageSize / MaxPageSize bound a single feed page.
	DefaultPageSize = 20
	MaxPageSize     = 50
	// MaxWindow bounds offset+limit. HNSW scans return at most ef_search rows
	// and the trending list holds this many entries.
	MaxWindow = database.HNSWEfSearch

	trendingCacheKey   = "trending"
	trendingCandidates = 1000
	maxCaptionRunes    = 2200
)

var (
	ErrUserNotFound    = errors.New("user not found")
	ErrUsernameTaken   = errors.New("username already taken")
	ErrInvalidArgument = errors.New("invalid argument")
)

// Post is the API representation of a post.
type Post struct {
	ID         string    `json:"id"`
	UserID     string    `json:"user_id"`
	Caption    string    `json:"caption"`
	ImageR2Key *string   `json:"image_r2_key,omitempty"`
	AudioR2Key *string   `json:"audio_r2_key,omitempty"`
	ImageURL   string    `json:"image_url,omitempty"`
	AudioURL   string    `json:"audio_url,omitempty"`
	LikeCount  int64     `json:"like_count"`
	ViewCount  int64     `json:"view_count"`
	CreatedAt  time.Time `json:"created_at"`
	Distance   *float64  `json:"distance,omitempty"`
}

// FeedPage is one page of the feed.
type FeedPage struct {
	Source string `json:"source"` // "personalized" or "trending"
	Posts  []Post `json:"posts"`
}

// User is the API representation of a user.
type User struct {
	ID          string    `json:"id"`
	Username    string    `json:"username"`
	DisplayName string    `json:"display_name"`
	CreatedAt   time.Time `json:"created_at"`
}

// NewPost is the input to CreatePost. Keys must already be validated.
type NewPost struct {
	UserID     string
	Caption    string
	ImageR2Key *string
	AudioR2Key *string
	Embedding  []float32
}

// Service implements feed queries on top of Postgres + pgvector.
type Service struct {
	pool      *pgxpool.Pool
	cache     *gocache.Cache
	flight    singleflight.Group
	ttl       time.Duration
	publicURL func(key string) string
}

// NewService creates a feed service. trendingTTL controls how long the
// trending fallback list lives in RAM (30s by default).
func NewService(pool *pgxpool.Pool, trendingTTL time.Duration, publicURL func(string) string) *Service {
	return &Service{
		pool:      pool,
		cache:     gocache.New(trendingTTL, 2*trendingTTL),
		ttl:       trendingTTL,
		publicURL: publicURL,
	}
}

// Feed returns a personalised page ordered by cosine distance between the
// user's preference embedding and each post's content embedding. Users without
// a preference vector (or when nothing matches) get the cached trending feed.
func (s *Service) Feed(ctx context.Context, userID string, limit, offset int) (FeedPage, error) {
	if limit < 1 || limit > MaxPageSize || offset < 0 || offset+limit > MaxWindow {
		return FeedPage{}, fmt.Errorf("%w: limit must be 1-%d and offset+limit <= %d", ErrInvalidArgument, MaxPageSize, MaxWindow)
	}

	var pref string
	err := s.pool.QueryRow(ctx,
		`SELECT preference_embedding::text FROM user_preferences WHERE user_id = $1::text::uuid`,
		userID).Scan(&pref)
	switch {
	case err == nil:
		posts, qerr := s.personalized(ctx, pref, limit, offset)
		if qerr != nil {
			return FeedPage{}, qerr
		}
		if len(posts) > 0 || offset > 0 {
			return FeedPage{Source: "personalized", Posts: posts}, nil
		}
	case !errors.Is(err, pgx.ErrNoRows):
		return FeedPage{}, fmt.Errorf("load preference: %w", err)
	}

	trending, err := s.Trending(ctx)
	if err != nil {
		return FeedPage{}, err
	}
	return FeedPage{Source: "trending", Posts: window(trending, limit, offset)}, nil
}

func (s *Service) personalized(ctx context.Context, pref string, limit, offset int) ([]Post, error) {
	// ORDER BY <distance expr> LIMIT lets the planner use the HNSW index.
	rows, err := s.pool.Query(ctx, `
		SELECT id::text, user_id::text, caption, image_r2_key, audio_r2_key,
		       like_count, view_count, created_at,
		       content_embedding <=> $1::vector AS distance
		FROM posts
		ORDER BY content_embedding <=> $1::vector
		LIMIT $2 OFFSET $3`, pref, limit, offset)
	if err != nil {
		return nil, fmt.Errorf("query personalized feed: %w", err)
	}
	return s.collect(rows, true)
}

// Trending returns the cached trending list, refreshing it from Postgres at
// most once per TTL. Concurrent misses share a single query (singleflight).
func (s *Service) Trending(ctx context.Context) ([]Post, error) {
	if v, ok := s.cache.Get(trendingCacheKey); ok {
		return v.([]Post), nil
	}
	v, err, _ := s.flight.Do(trendingCacheKey, func() (any, error) {
		if v, ok := s.cache.Get(trendingCacheKey); ok {
			return v, nil
		}
		// Detach from the caller so one cancelled request cannot fail the
		// refresh for everyone waiting on it.
		qctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
		defer cancel()
		posts, err := s.queryTrending(qctx)
		if err != nil {
			return nil, err
		}
		s.cache.Set(trendingCacheKey, posts, s.ttl)
		return posts, nil
	})
	if err != nil {
		return nil, err
	}
	return v.([]Post), nil
}

func (s *Service) queryTrending(ctx context.Context) ([]Post, error) {
	// Hacker-News-style gravity over the most recent posts: engagement decays
	// with age so the list keeps moving.
	rows, err := s.pool.Query(ctx, `
		WITH recent AS (
			SELECT id, user_id, caption, image_r2_key, audio_r2_key,
			       like_count, view_count, created_at
			FROM posts
			ORDER BY created_at DESC
			LIMIT $1
		)
		SELECT id::text, user_id::text, caption, image_r2_key, audio_r2_key,
		       like_count, view_count, created_at
		FROM recent
		ORDER BY (like_count * 3 + view_count + 1)
		         / POWER(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0 + 2, 1.5) DESC,
		         created_at DESC
		LIMIT $2`, trendingCandidates, MaxWindow)
	if err != nil {
		return nil, fmt.Errorf("query trending feed: %w", err)
	}
	return s.collect(rows, false)
}

func (s *Service) collect(rows pgx.Rows, withDistance bool) ([]Post, error) {
	defer rows.Close()
	posts := make([]Post, 0, 32)
	for rows.Next() {
		var p Post
		dest := []any{&p.ID, &p.UserID, &p.Caption, &p.ImageR2Key, &p.AudioR2Key,
			&p.LikeCount, &p.ViewCount, &p.CreatedAt}
		if withDistance {
			dest = append(dest, &p.Distance)
		}
		if err := rows.Scan(dest...); err != nil {
			return nil, fmt.Errorf("scan post: %w", err)
		}
		s.decorate(&p)
		posts = append(posts, p)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("iterate posts: %w", err)
	}
	return posts, nil
}

func (s *Service) decorate(p *Post) {
	if p.ImageR2Key != nil {
		p.ImageURL = s.publicURL(*p.ImageR2Key)
	}
	if p.AudioR2Key != nil {
		p.AudioURL = s.publicURL(*p.AudioR2Key)
	}
}

// CreatePost stores post metadata after the client finished uploading to R2.
func (s *Service) CreatePost(ctx context.Context, in NewPost) (Post, error) {
	if in.ImageR2Key == nil && in.AudioR2Key == nil {
		return Post{}, fmt.Errorf("%w: image_r2_key or audio_r2_key is required", ErrInvalidArgument)
	}
	if n := len([]rune(in.Caption)); n > maxCaptionRunes {
		return Post{}, fmt.Errorf("%w: caption exceeds %d characters", ErrInvalidArgument, maxCaptionRunes)
	}
	var embedding *string
	if in.Embedding != nil {
		v, err := FormatVector(in.Embedding)
		if err != nil {
			return Post{}, err
		}
		embedding = &v
	}

	var p Post
	err := s.pool.QueryRow(ctx, `
		INSERT INTO posts (user_id, caption, image_r2_key, audio_r2_key, content_embedding)
		VALUES ($1::text::uuid, $2, $3, $4, $5::vector)
		RETURNING id::text, user_id::text, caption, image_r2_key, audio_r2_key,
		          like_count, view_count, created_at`,
		in.UserID, in.Caption, in.ImageR2Key, in.AudioR2Key, embedding,
	).Scan(&p.ID, &p.UserID, &p.Caption, &p.ImageR2Key, &p.AudioR2Key,
		&p.LikeCount, &p.ViewCount, &p.CreatedAt)
	if err != nil {
		if isPgCode(err, "23503") {
			return Post{}, ErrUserNotFound
		}
		return Post{}, fmt.Errorf("insert post: %w", err)
	}
	s.decorate(&p)
	return p, nil
}

// CreateUser registers a user.
func (s *Service) CreateUser(ctx context.Context, username, displayName string) (User, error) {
	username = strings.ToLower(strings.TrimSpace(username))
	if !validUsername(username) {
		return User{}, fmt.Errorf("%w: username must be 3-30 chars of a-z, 0-9, '_' or '.'", ErrInvalidArgument)
	}
	if len([]rune(displayName)) > 64 {
		return User{}, fmt.Errorf("%w: display_name exceeds 64 characters", ErrInvalidArgument)
	}
	var u User
	err := s.pool.QueryRow(ctx, `
		INSERT INTO users (username, display_name) VALUES ($1, $2)
		RETURNING id::text, username, display_name, created_at`,
		username, displayName).Scan(&u.ID, &u.Username, &u.DisplayName, &u.CreatedAt)
	if err != nil {
		if isPgCode(err, "23505") {
			return User{}, ErrUsernameTaken
		}
		return User{}, fmt.Errorf("insert user: %w", err)
	}
	return u, nil
}

// SetPreferences upserts a user's taste embedding.
func (s *Service) SetPreferences(ctx context.Context, userID string, embedding []float32) error {
	v, err := FormatVector(embedding)
	if err != nil {
		return err
	}
	_, err = s.pool.Exec(ctx, `
		INSERT INTO user_preferences (user_id, preference_embedding, updated_at)
		VALUES ($1::text::uuid, $2::vector, NOW())
		ON CONFLICT (user_id) DO UPDATE
		SET preference_embedding = EXCLUDED.preference_embedding, updated_at = NOW()`,
		userID, v)
	if err != nil {
		if isPgCode(err, "23503") {
			return ErrUserNotFound
		}
		return fmt.Errorf("upsert preferences: %w", err)
	}
	return nil
}

// FormatVector validates an embedding and renders pgvector's text form.
// Zero vectors are rejected because cosine distance is undefined for them.
func FormatVector(v []float32) (string, error) {
	if len(v) != EmbeddingDims {
		return "", fmt.Errorf("%w: embedding must have exactly %d dimensions", ErrInvalidArgument, EmbeddingDims)
	}
	var b strings.Builder
	b.WriteByte('[')
	nonZero := false
	for i, f := range v {
		if math.IsNaN(float64(f)) || math.IsInf(float64(f), 0) {
			return "", fmt.Errorf("%w: embedding values must be finite", ErrInvalidArgument)
		}
		if f != 0 {
			nonZero = true
		}
		if i > 0 {
			b.WriteByte(',')
		}
		b.WriteString(strconv.FormatFloat(float64(f), 'f', -1, 32))
	}
	b.WriteByte(']')
	if !nonZero {
		return "", fmt.Errorf("%w: embedding must not be the zero vector", ErrInvalidArgument)
	}
	return b.String(), nil
}

func window(posts []Post, limit, offset int) []Post {
	if offset >= len(posts) {
		return []Post{}
	}
	end := offset + limit
	if end > len(posts) {
		end = len(posts)
	}
	// Return a copy so callers can never mutate the shared cached slice.
	out := make([]Post, end-offset)
	copy(out, posts[offset:end])
	return out
}

func validUsername(s string) bool {
	if len(s) < 3 || len(s) > 30 {
		return false
	}
	for _, r := range s {
		if !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '_' || r == '.') {
			return false
		}
	}
	return true
}

func isPgCode(err error, code string) bool {
	var pgErr *pgconn.PgError
	return errors.As(err, &pgErr) && pgErr.Code == code
}
