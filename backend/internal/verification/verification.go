// Package verification proves who people are from an IC or passport and a selfie
// video. A person reviews every request. The design is in IDENTITY.md.
package verification

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"math/big"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/secret"
	"lensdm/internal/storage"
)

const (
	codeLifetime = 30 * time.Minute
	maxPerWeek   = 5
	// keepFiles leaves time for a dispute before the ID photos are erased.
	keepFiles = 30 * 24 * time.Hour
)

var (
	errNoProfile  = errors.New("create your profile first")
	errNoPhoto    = errors.New("add a profile photo first; it is compared with your selfie video")
	errCode       = errors.New("the code has expired; ask for a new one and record the video again")
	errPending    = errors.New("your last request is still being reviewed")
	errAlready    = errors.New("this kind of document is already verified")
	errTooMany    = errors.New("too many requests this week")
	errNotFound   = errors.New("not found")
	errNotPending = invalidError("this request was already decided")
)

type invalidError string

func (e invalidError) Error() string { return string(e) }

func invalid(format string, args ...any) error { return invalidError(fmt.Sprintf(format, args...)) }

// IsInvalid reports whether err is a mistake whose text can be shown.
func IsInvalid(err error) bool {
	var bad invalidError
	return errors.As(err, &bad)
}

// IsNotFound reports whether err means the request does not exist.
func IsNotFound(err error) bool { return errors.Is(err, errNotFound) }

// Service implements the package.
type Service struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	hasher  *secret.Hasher
	logger  *slog.Logger
}

// New returns a Service.
func New(pool *pgxpool.Pool, uploads *storage.Uploads, hasher *secret.Hasher, logger *slog.Logger) *Service {
	return &Service{pool, uploads, hasher, logger}
}

func (s *Service) hash(docType, country, normalized string) []byte {
	return s.hasher.Hash(docType, country+":"+normalized)
}

// Code is what someone says in their selfie video.
type Code struct {
	Code      string    `json:"code"`
	ExpiresAt time.Time `json:"expires_at"`
}

// NewCode replaces the person's code.
func (s *Service) NewCode(ctx context.Context, personID string) (Code, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(10000))
	if err != nil {
		return Code{}, err
	}
	c := Code{fmt.Sprintf("%04d", n), time.Now().Add(codeLifetime).UTC().Truncate(time.Second)}
	_, err = s.pool.Exec(ctx, `INSERT INTO verification_codes (person_id, code, expires_at) VALUES ($1, $2, $3)
ON CONFLICT (person_id) DO UPDATE SET code = EXCLUDED.code, expires_at = EXCLUDED.expires_at`, personID, c.Code, c.ExpiresAt)
	return c, err
}

// Input is a request to be verified.
type Input struct {
	DocumentType   string `json:"document_type"` // ic or passport
	Country        string `json:"country"`
	DocumentNumber string `json:"document_number"`
	FrontUploadID  string `json:"front_upload_id"`
	BackUploadID   string `json:"back_upload_id"` // IC only
	VideoUploadID  string `json:"video_upload_id"`
}

// Status is how someone's verification stands.
type Status struct {
	Verified bool     `json:"verified"`
	Request  *Request `json:"request"` // the latest, or null
}

// Request is one request to be verified.
type Request struct {
	ID           string     `json:"id"`
	DocumentType string     `json:"document_type"`
	Status       string     `json:"status"` // pending, approved or rejected
	Reason       *Reason    `json:"reason"` // only when rejected
	CreatedAt    time.Time  `json:"created_at"`
	ReviewedAt   *time.Time `json:"reviewed_at"`
}

// Status returns how the person's verification stands.
func (s *Service) Status(ctx context.Context, personID string) (Status, error) {
	var out Status
	if err := s.pool.QueryRow(ctx, `SELECT verified_at IS NOT NULL FROM people WHERE id = $1`, personID).Scan(&out.Verified); err != nil {
		return out, err
	}
	var r Request
	err := s.pool.QueryRow(ctx, `
SELECT r.id::text, d.type, r.status, r.decision_reason, r.created_at, r.reviewed_at
FROM verification_requests r JOIN identity_docs d ON d.id = r.identity_doc_id
WHERE r.person_id = $1 ORDER BY r.created_at DESC LIMIT 1`, personID).
		Scan(&r.ID, &r.DocumentType, &r.Status, &r.Reason, &r.CreatedAt, &r.ReviewedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return out, nil
	}
	r.CreatedAt = r.CreatedAt.UTC()
	if r.ReviewedAt != nil {
		*r.ReviewedAt = r.ReviewedAt.UTC()
	}
	out.Request = &r
	return out, err
}

// Submit asks for a review. It never says that a document is already used by
// someone else: that would let anyone find out who is on lensDM. The reviewer
// sees it instead.
func (s *Service) Submit(ctx context.Context, accountID, personID string, in Input) (Status, error) {
	number, err := normalizeNumber(in.DocumentType, in.Country, in.DocumentNumber)
	if err != nil {
		return Status{}, err
	}
	if (in.DocumentType == IC) != (in.BackUploadID != "") {
		return Status{}, invalid("back_upload_id is required for an IC, and only for an IC")
	}
	if err := s.uploads.Check(ctx, accountID, in.FrontUploadID, storage.VerificationPhoto); err != nil {
		return Status{}, err
	}
	if in.BackUploadID != "" {
		if err := s.uploads.Check(ctx, accountID, in.BackUploadID, storage.VerificationPhoto); err != nil {
			return Status{}, err
		}
	}
	if err := s.uploads.Check(ctx, accountID, in.VideoUploadID, storage.VerificationVideo); err != nil {
		return Status{}, err
	}

	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT 1 FROM people WHERE id = $1 FOR UPDATE`, personID); err != nil {
			return err
		}
		var profile, photo, pending, already bool
		var recent int
		if err := tx.QueryRow(ctx, `
SELECT EXISTS (SELECT 1 FROM profiles WHERE person_id = $1),
       EXISTS (SELECT 1 FROM profiles p JOIN profile_photos ph ON ph.profile_id = p.id WHERE p.person_id = $1 AND ph.status <> 'rejected'),
       EXISTS (SELECT 1 FROM verification_requests WHERE person_id = $1 AND status = 'pending'),
       EXISTS (SELECT 1 FROM identity_docs WHERE person_id = $1 AND type = $2 AND status = 'approved'),
       (SELECT count(*) FROM verification_requests WHERE person_id = $1 AND created_at > NOW() - INTERVAL '7 days')`,
			personID, in.DocumentType).Scan(&profile, &photo, &pending, &already, &recent); err != nil {
			return err
		}
		switch {
		case !profile:
			return errNoProfile
		case !photo:
			return errNoPhoto
		case pending:
			return errPending
		case already:
			return errAlready
		case recent >= maxPerWeek:
			return errTooMany
		}
		var code string
		err := tx.QueryRow(ctx, `DELETE FROM verification_codes WHERE person_id = $1 AND expires_at > NOW() RETURNING code`, personID).Scan(&code)
		if errors.Is(err, pgx.ErrNoRows) {
			return errCode
		}
		if err != nil {
			return err
		}
		front, err := s.uploads.Attach(ctx, tx, accountID, in.FrontUploadID)
		if err != nil {
			return err
		}
		var back *string
		if in.BackUploadID != "" {
			key, err := s.uploads.Attach(ctx, tx, accountID, in.BackUploadID)
			if err != nil {
				return err
			}
			back = &key
		}
		video, err := s.uploads.Attach(ctx, tx, accountID, in.VideoUploadID)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `
WITH doc AS (INSERT INTO identity_docs (person_id, type, country, number_hash) VALUES ($1, $2, $3, $4) RETURNING id)
INSERT INTO verification_requests (person_id, identity_doc_id, spoken_code, document_front_key, document_back_key, selfie_video_key)
SELECT $1, id, $5, $6, $7, $8 FROM doc`, personID, in.DocumentType, in.Country, s.hash(in.DocumentType, in.Country, number), code, front, back, video)
		return err
	})
	if err != nil {
		return Status{}, err
	}
	return s.Status(ctx, personID)
}

// CleanUp erases ID photos and videos some time after the decision. The files
// themselves go in the next clean-up of unused files.
func (s *Service) CleanUp(ctx context.Context) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `DELETE FROM verification_codes WHERE expires_at < NOW()`); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `
UPDATE verification_requests SET files_deleted_at = NOW()
WHERE files_deleted_at IS NULL AND reviewed_at < NOW() - $1::interval
RETURNING document_front_key, COALESCE(document_back_key, ''), selfie_video_key`, keepFiles)
		if err != nil {
			return err
		}
		var keys []string
		var front, back, video string
		if _, err := pgx.ForEachRow(rows, []any{&front, &back, &video}, func() error {
			keys = append(keys, front, back, video)
			return nil
		}); err != nil {
			return err
		}
		for _, key := range keys {
			if err := s.uploads.Detach(ctx, tx, storage.Verification, key); err != nil {
				return err
			}
		}
		return nil
	})
}
