package storage

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Purpose says what an upload is for. It decides the bucket and the limits.
type Purpose string

// What files are for.
const (
	ProfilePhoto      Purpose = "profile_photo"
	PostPhoto         Purpose = "post_photo"
	PostAudio         Purpose = "post_audio"
	ChatPhoto         Purpose = "chat_photo"
	VerificationPhoto Purpose = "verification_photo" // of an IC or passport
	VerificationVideo Purpose = "verification_video" // the selfie video
)

type rule struct {
	bucket   Bucket
	types    map[string]string // content type → file extension
	maxBytes int64
}

var rules = map[Purpose]rule{
	ProfilePhoto:      {Media, map[string]string{"image/jpeg": "jpg", "image/webp": "webp"}, 2 << 20},
	PostPhoto:         {Media, map[string]string{"image/jpeg": "jpg", "image/webp": "webp"}, 2 << 20},
	PostAudio:         {Media, map[string]string{"audio/mp4": "m4a"}, 3 << 20},
	ChatPhoto:         {Chat, map[string]string{"image/jpeg": "jpg", "image/webp": "webp"}, 2 << 20},
	VerificationPhoto: {Verification, map[string]string{"image/jpeg": "jpg"}, 5 << 20},
	VerificationVideo: {Verification, map[string]string{"video/mp4": "mp4"}, 20 << 20},
}

const (
	uploadsPerHour = 60
	keepUnattached = 24 * time.Hour
	attachWithin   = keepUnattached - time.Hour // never race the clean-up
)

// Errors shown to apps.
var (
	ErrPurpose     = errors.New("unknown upload purpose")
	ErrContentType = errors.New("this file type is not allowed here")
	ErrSize        = errors.New("the file is empty or too large")
	ErrTooMany     = errors.New("too many uploads; try again later")
	ErrNoUpload    = errors.New("no such upload, or it was already used")
	ErrNotUploaded = errors.New("the file has not been uploaded yet")
	ErrContents    = errors.New("the file is not what it was declared to be")
)

// Uploads tracks every file from the moment its link is made, so files nobody
// uses are always found and deleted.
type Uploads struct {
	pool   *pgxpool.Pool
	r2     *R2
	logger *slog.Logger
}

// NewUploads returns an Uploads.
func NewUploads(pool *pgxpool.Pool, r2 *R2, logger *slog.Logger) *Uploads {
	return &Uploads{pool, r2, logger}
}

// PublicURL returns the CDN link of a file in the media bucket.
func (u *Uploads) PublicURL(key string) string { return u.r2.PublicURL(key) }

// PrivateURL returns a link to a private file that works for a few minutes.
// Check who is asking first.
func (u *Uploads) PrivateURL(ctx context.Context, b Bucket, key string) (string, error) {
	return u.r2.presignGet(ctx, b, key)
}

// LongestLink is how long a private link can work at most.
const LongestLink = 7 * 24 * time.Hour

// LongPrivateURL is PrivateURL for someone's own files in the copy of their
// data, which they may open days later.
func (u *Uploads) LongPrivateURL(ctx context.Context, b Bucket, key string) (string, error) {
	return u.r2.presignGetFor(ctx, b, key, LongestLink)
}

// Upload tells an app how to send one file.
type Upload struct {
	ID        string            `json:"id"`
	URL       string            `json:"url"`
	Method    string            `json:"method"`
	Headers   map[string]string `json:"headers"`
	ExpiresAt time.Time         `json:"expires_at"`
}

// Create makes an upload link for one file of exactly this type and size.
func (u *Uploads) Create(ctx context.Context, accountID string, p Purpose, contentType string, size int64) (Upload, error) {
	r, ok := rules[p]
	if !ok {
		return Upload{}, ErrPurpose
	}
	ext, ok := r.types[contentType]
	if !ok {
		return Upload{}, ErrContentType
	}
	if size <= 0 || size > r.maxBytes {
		return Upload{}, fmt.Errorf("%w: the limit is %d bytes", ErrSize, r.maxBytes)
	}
	var recent int
	if err := u.pool.QueryRow(ctx, `SELECT count(*) FROM uploads WHERE account_id = $1 AND created_at > NOW() - INTERVAL '1 hour'`,
		accountID).Scan(&recent); err != nil {
		return Upload{}, err
	}
	if recent >= uploadsPerHour {
		return Upload{}, ErrTooMany
	}

	now := time.Now().UTC()
	key := fmt.Sprintf("%s/%s/%s.%s", p, now.Format("2006/01/02"), uuid.New(), ext)
	url, headers, err := u.r2.presignPut(ctx, r.bucket, key, contentType, size)
	if err != nil {
		return Upload{}, err
	}
	out := Upload{URL: url, Method: "PUT", Headers: headers, ExpiresAt: now.Add(u.r2.ttl).Truncate(time.Second)}
	err = u.pool.QueryRow(ctx, `
INSERT INTO uploads (account_id, bucket, object_key, content_type, size_bytes)
VALUES ($1, $2, $3, $4, $5) RETURNING id::text`, accountID, string(r.bucket), key, contentType, size).Scan(&out.ID)
	return out, err
}

// Check confirms that this account uploaded the file and that its contents
// are what was declared. Call it before the transaction that uses Attach.
func (u *Uploads) Check(ctx context.Context, accountID, uploadID string, p Purpose) error {
	var bucket Bucket
	var key, contentType string
	var size int64
	err := u.pool.QueryRow(ctx, `
SELECT bucket, object_key, content_type, size_bytes FROM uploads
WHERE id = $1 AND account_id = $2 AND attached_at IS NULL`, uploadID, accountID).Scan(&bucket, &key, &contentType, &size)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && !strings.HasPrefix(key, string(p)+"/")) {
		return ErrNoUpload
	}
	if err != nil {
		return err
	}
	gotSize, gotType, err := u.r2.inspect(ctx, bucket, key)
	if errors.Is(err, errNoObject) {
		return ErrNotUploaded
	}
	if err != nil {
		return err
	}
	// MP4 audio and video share one format, and many recorders do not say which.
	if contentType == "audio/mp4" && gotType == "video/mp4" {
		gotType = contentType
	}
	if gotSize != size || gotType != contentType {
		return fmt.Errorf("%w: declared %s, found %s", ErrContents, contentType, gotType)
	}
	return nil
}

// Attach marks a checked upload as used and returns its key.
func (u *Uploads) Attach(ctx context.Context, tx pgx.Tx, accountID, uploadID string) (key string, err error) {
	err = tx.QueryRow(ctx, `
UPDATE uploads SET attached_at = NOW()
WHERE id = $1 AND account_id = $2 AND attached_at IS NULL AND created_at > NOW() - $3::interval
RETURNING object_key`, uploadID, accountID, attachWithin).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNoUpload
	}
	return key, err
}

// Detach marks a file as no longer used. The next clean-up deletes it.
func (u *Uploads) Detach(ctx context.Context, tx pgx.Tx, b Bucket, key string) error {
	// Backdated, so it cannot be attached again and is deleted soon.
	_, err := tx.Exec(ctx, `
UPDATE uploads SET attached_at = NULL, created_at = LEAST(created_at, NOW() - $3::interval)
WHERE bucket = $1 AND object_key = $2`, string(b), key, keepUnattached)
	return err
}

// unusedSQL finds files nobody uses: never attached, detached, or owned by a
// deleted account. The hour lets upload links that are still valid run out.
const unusedSQL = `((attached_at IS NULL AND created_at <= NOW() - $1::interval)
	OR (account_id IS NULL AND created_at < NOW() - INTERVAL '1 hour'))`

// CleanUp deletes unused files.
func (u *Uploads) CleanUp(ctx context.Context) error {
	rows, err := u.pool.Query(ctx, `SELECT id::text FROM uploads WHERE `+unusedSQL+` LIMIT 1000`, keepUnattached)
	if err != nil {
		return err
	}
	ids, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return err
	}
	var errs []error
	for _, id := range ids {
		// The row lock stops anyone attaching the file while it is deleted.
		// If deleting the file fails, the row stays and is tried again later.
		err := pgx.BeginFunc(ctx, u.pool, func(tx pgx.Tx) error {
			var bucket Bucket
			var key string
			err := tx.QueryRow(ctx, `DELETE FROM uploads WHERE id = $2 AND `+unusedSQL+` RETURNING bucket, object_key`,
				keepUnattached, id).Scan(&bucket, &key)
			if errors.Is(err, pgx.ErrNoRows) {
				return nil
			}
			if err != nil {
				return err
			}
			return u.r2.remove(ctx, bucket, key)
		})
		if err != nil {
			errs = append(errs, err)
			if len(errs) == 5 { // storage is down: stop until the next run
				break
			}
		}
	}
	if len(ids) > 0 {
		u.logger.Info("unused files cleaned up", "found", len(ids), "failed", len(errs))
	}
	return errors.Join(errs...)
}
