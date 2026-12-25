package verification

import (
	"bytes"
	"context"
	"errors"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"lensdm/internal/adminlog"
	"lensdm/internal/storage"
)

// Reason is why a request was rejected. The app explains it in the person's
// language.
type Reason string

// Reasons lists every reason with a description for the reviewer.
var Reasons = []struct {
	Reason Reason
	Label  string
}{
	{"document_unclear", "The document photo is unclear or incomplete"},
	{"document_mismatch", "The document does not match what they typed or their profile name"},
	{"date_of_birth_mismatch", "The date of birth is not the one in their profile"},
	{"selfie_unclear", "The video is unclear, or they did not turn their head"},
	{"wrong_code", "They did not say the right code"},
	{"selfie_mismatch", "The person in the video is not the person on the document"},
	{"photos_mismatch", "The profile photos show someone else"},
	{"document_in_use", "They are already verified on another account"},
	{"not_accepted", "Another reason"},
}

// Waiting is a line in the review queue.
type Waiting struct {
	ID, DocumentType, FirstName, Handle string
	CreatedAt                           time.Time
}

// Queue returns the requests waiting for review, oldest first.
func (s *Service) Queue(ctx context.Context) ([]Waiting, error) {
	rows, err := s.pool.Query(ctx, `
SELECT r.id::text, d.type, p.first_name, p.handle, r.created_at
FROM verification_requests r JOIN identity_docs d ON d.id = r.identity_doc_id JOIN profiles p ON p.person_id = r.person_id
WHERE r.status = 'pending' ORDER BY r.created_at LIMIT 200`)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowToStructByPos[Waiting])
}

// Other is another account that may belong to the same human.
type Other struct {
	AccountID, LegalName, Handle string
}

// Photo is a profile photo to compare with the video.
type Photo struct{ ID, URL, Status string }

// Detail is everything a reviewer needs to decide.
type Detail struct {
	ID, PersonID, AccountID, AccountStatus string
	Status, Reason, ReviewedBy             string
	DocumentType, Country, SpokenCode      string
	HasBack, FilesDeleted, Verified        bool
	CreatedAt                              time.Time
	ReviewedAt                             *time.Time
	ProfileID, FirstName, LastName, Gender string
	DateOfBirth                            time.Time
	Photos                                 []Photo
	Banned                                 bool    // this document belongs to a banned person
	SameDocument                           []Other // already verified with this document
	SameBirthday                           []Other // verified, with the same date of birth
}

// Seen identifies the profile details the reviewer looked at.
func (d Detail) Seen() string { return d.FirstName + "|" + d.LastName + "|" + d.Gender }

// Detail returns one request.
func (s *Service) Detail(ctx context.Context, id string) (Detail, error) {
	d := Detail{ID: id}
	var hash []byte
	err := s.pool.QueryRow(ctx, `
SELECT r.person_id::text, a.id::text, a.status, r.status, COALESCE(r.decision_reason, ''), COALESCE(r.reviewed_by, ''),
       d.type, d.country, r.spoken_code, r.document_back_key IS NOT NULL, r.files_deleted_at IS NOT NULL, pe.verified_at IS NOT NULL,
       r.created_at, r.reviewed_at, p.id::text, p.first_name, p.last_name, pd.gender, p.date_of_birth, d.number_hash
FROM verification_requests r
JOIN identity_docs d ON d.id = r.identity_doc_id
JOIN people pe ON pe.id = r.person_id
JOIN accounts a ON a.person_id = pe.id
JOIN profiles p ON p.person_id = pe.id
JOIN profile_details pd ON pd.profile_id = p.id
WHERE r.id = $1`, id).Scan(&d.PersonID, &d.AccountID, &d.AccountStatus, &d.Status, &d.Reason, &d.ReviewedBy,
		&d.DocumentType, &d.Country, &d.SpokenCode, &d.HasBack, &d.FilesDeleted, &d.Verified,
		&d.CreatedAt, &d.ReviewedAt, &d.ProfileID, &d.FirstName, &d.LastName, &d.Gender, &d.DateOfBirth, &hash)
	if errors.Is(err, pgx.ErrNoRows) {
		return d, errNotFound
	}
	if err != nil {
		return d, err
	}
	rows, err := s.pool.Query(ctx, `SELECT id::text, object_key, status FROM profile_photos WHERE profile_id = $1 ORDER BY position, id`, d.ProfileID)
	if err != nil {
		return d, err
	}
	if d.Photos, err = pgx.CollectRows(rows, pgx.RowToStructByPos[Photo]); err != nil {
		return d, err
	}
	for i := range d.Photos {
		d.Photos[i].URL = s.uploads.PublicURL(d.Photos[i].URL)
	}
	if err := s.pool.QueryRow(ctx, bannedSQL, d.DocumentType, hash).Scan(&d.Banned); err != nil {
		return d, err
	}
	const others = `
SELECT a.id::text, COALESCE(pe.legal_name, ''), COALESCE(p.handle, '')
FROM people pe JOIN accounts a ON a.person_id = pe.id LEFT JOIN profiles p ON p.person_id = pe.id
WHERE pe.id <> $1 AND `
	if rows, err = s.pool.Query(ctx, others+`EXISTS (SELECT 1 FROM identity_docs o WHERE o.person_id = pe.id
		AND o.type = $2 AND o.country = $3 AND o.number_hash = $4 AND o.status = 'approved')`, d.PersonID, d.DocumentType, d.Country, hash); err != nil {
		return d, err
	}
	if d.SameDocument, err = pgx.CollectRows(rows, pgx.RowToStructByPos[Other]); err != nil {
		return d, err
	}
	if rows, err = s.pool.Query(ctx, others+`pe.verified_at IS NOT NULL AND pe.date_of_birth = $2 ORDER BY pe.legal_name LIMIT 50`, d.PersonID, d.DateOfBirth); err != nil {
		return d, err
	}
	d.SameBirthday, err = pgx.CollectRows(rows, pgx.RowToStructByPos[Other])
	return d, err
}

const bannedSQL = `SELECT EXISTS (SELECT 1 FROM banned_identifiers WHERE type = $1 AND value_hash = $2)`

// OpenFile records that viewer opened a file ("front", "back" or "video") and
// returns a short-lived link to it.
func (s *Service) OpenFile(ctx context.Context, viewer, requestID, file string) (url string, err error) {
	column, ok := map[string]string{"front": "document_front_key", "back": "document_back_key", "video": "selfie_video_key"}[file]
	if !ok {
		return "", errNotFound
	}
	var key string
	err = s.pool.QueryRow(ctx, `
INSERT INTO verification_views (request_id, viewer, object_key)
SELECT id, $2, `+column+` FROM verification_requests
WHERE id = $1 AND `+column+` IS NOT NULL AND files_deleted_at IS NULL RETURNING object_key`, requestID, viewer).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", errNotFound
	}
	if err != nil {
		return "", err
	}
	return s.uploads.PrivateURL(ctx, storage.Verification, key)
}

// Approval is what the reviewer read on the document, typed again by hand.
type Approval struct {
	LegalName, DateOfBirth, Number string
	Seen                           string   // Detail.Seen of the page they looked at
	SeenPhotos                     []string // photos they compared
	Confirmed                      bool     // approve despite warnings
}

// pendingRequest locks the person, then the request.
func pendingRequest(ctx context.Context, tx pgx.Tx, id string) (personID, docID string, err error) {
	err = tx.QueryRow(ctx, `SELECT pe.id::text FROM people pe JOIN verification_requests r ON r.person_id = pe.id
WHERE r.id = $1 FOR UPDATE OF pe`, id).Scan(&personID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", errNotFound
	}
	if err != nil {
		return "", "", err
	}
	var status string
	if err := tx.QueryRow(ctx, `SELECT status, identity_doc_id::text FROM verification_requests WHERE id = $1 FOR UPDATE`, id).Scan(&status, &docID); err != nil {
		return "", "", err
	}
	if status != "pending" {
		return "", "", errNotPending
	}
	return personID, docID, nil
}

// Approve verifies the person.
func (s *Service) Approve(ctx context.Context, admin, id string, in Approval) error {
	in.LegalName = strings.Join(strings.Fields(in.LegalName), " ")
	if in.LegalName == "" || len(in.LegalName) > 300 {
		return invalid("type the full name on the document")
	}
	born, err := time.Parse(time.DateOnly, strings.TrimSpace(in.DateOfBirth))
	if err != nil {
		return invalid("type the date of birth on the document")
	}
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		personID, docID, err := pendingRequest(ctx, tx, id)
		if err != nil {
			return err
		}
		var d Detail
		var docType, country, accountStatus string
		var typedHash []byte
		if err := tx.QueryRow(ctx, `
SELECT d.type, d.country, d.number_hash, a.status, p.id::text, p.first_name, p.last_name, pd.gender, p.date_of_birth
FROM identity_docs d JOIN accounts a ON a.person_id = d.person_id JOIN profiles p ON p.person_id = d.person_id
JOIN profile_details pd ON pd.profile_id = p.id WHERE d.id = $1`, docID).
			Scan(&docType, &country, &typedHash, &accountStatus, &d.ProfileID, &d.FirstName, &d.LastName, &d.Gender, &d.DateOfBirth); err != nil {
			return err
		}
		if accountStatus != "active" {
			return invalid("this account is %s", accountStatus)
		}
		if d.Seen() != in.Seen {
			return invalid("the profile changed while you were reviewing; reload the page and check again")
		}
		if !born.Equal(d.DateOfBirth) {
			return invalid("the profile says born %s; if you read the document correctly, reject the request", d.DateOfBirth.Format(time.DateOnly))
		}
		number, err := normalizeNumber(docType, country, in.Number)
		if err != nil {
			return err
		}
		hash := s.hash(docType, country, number)
		var banned bool
		if err := tx.QueryRow(ctx, bannedSQL, docType, hash).Scan(&banned); err != nil {
			return err
		}
		if banned {
			return invalid("this document belongs to a banned person")
		}

		var warnings []string
		if !bytes.Equal(hash, typedHash) {
			warnings = append(warnings, "the number is not the one the person typed")
		}
		if docType == IC {
			if nicBorn, gender, _ := nicBirth(number); !nicBorn.Equal(born) || gender != d.Gender {
				warnings = append(warnings, "the IC number belongs to someone "+gender+" born "+nicBorn.Format(time.DateOnly))
			}
		}
		if len(warnings) > 0 && !in.Confirmed {
			return invalid("check again: %s. If it is still right, tick the box and approve", strings.Join(warnings, "; "))
		}

		if _, err := tx.Exec(ctx, `UPDATE identity_docs SET status = 'approved', number_hash = $2, decided_at = NOW() WHERE id = $1`, docID, hash); err != nil {
			return err
		}
		// A second document keeps the name from the first.
		if _, err := tx.Exec(ctx, `UPDATE people SET legal_name = CASE WHEN verified_at IS NULL THEN $2 ELSE legal_name END,
    date_of_birth = $3, verified_at = COALESCE(verified_at, NOW()) WHERE id = $1`, personID, in.LegalName, born); err != nil {
			return err
		}
		if err := decide(ctx, tx, id, admin, "approved", nil); err != nil {
			return err
		}
		// One free month per document, also for someone with several logins.
		if _, err := tx.Exec(ctx, `SELECT use_trial(a.id, $2, $3) FROM accounts a WHERE a.person_id = $1`, personID, docType, hash); err != nil {
			return err
		}
		// Photos added since the page was opened have not been compared.
		if in.SeenPhotos == nil {
			in.SeenPhotos = []string{}
		}
		if _, err := tx.Exec(ctx, `UPDATE profile_photos SET status = 'pending'
WHERE profile_id = $1 AND status = 'approved' AND NOT (id = ANY ($2::uuid[]))`, d.ProfileID, in.SeenPhotos); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE profile_photos SET status = 'approved'
WHERE profile_id = $1 AND status = 'pending' AND id = ANY ($2::uuid[])`, d.ProfileID, in.SeenPhotos); err != nil {
			return err
		}
		return adminlog.Record(ctx, tx, admin, "approve_verification", "person", personID, map[string]any{"request": id, "warnings": warnings})
	})
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.ConstraintName == "identity_docs_approved_key" {
		return invalid("another account is already verified with this document; see below, and reject this request or remove the other verification first")
	}
	return err
}

// Reject turns a request down. note is for administrators only.
func (s *Service) Reject(ctx context.Context, admin, id string, reason Reason, note string) error {
	if !slices.ContainsFunc(Reasons, func(r struct {
		Reason Reason
		Label  string
	}) bool {
		return r.Reason == reason
	}) {
		return invalid("choose a reason")
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		personID, docID, err := pendingRequest(ctx, tx, id)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE identity_docs SET status = 'rejected', decided_at = NOW() WHERE id = $1`, docID); err != nil {
			return err
		}
		if err := decide(ctx, tx, id, admin, "rejected", &reason); err != nil {
			return err
		}
		return adminlog.Record(ctx, tx, admin, "reject_verification", "person", personID, map[string]any{"request": id, "reason": reason, "note": note})
	})
}

func decide(ctx context.Context, tx pgx.Tx, id, admin, status string, reason *Reason) error {
	_, err := tx.Exec(ctx, `UPDATE verification_requests SET status = $2, decision_reason = $3, reviewed_by = $4, reviewed_at = NOW() WHERE id = $1`,
		id, status, reason, admin)
	return err
}

// Revoke undoes a verification and frees the documents, for example when the
// real owner of an IC turns up.
func (s *Service) Revoke(ctx context.Context, admin, personID, note string) error {
	if strings.TrimSpace(note) == "" {
		return invalid("write why")
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `UPDATE people SET verified_at = NULL, legal_name = NULL, date_of_birth = NULL WHERE id = $1 AND verified_at IS NOT NULL`, personID)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return invalid("this person is not verified")
		}
		if _, err := tx.Exec(ctx, `UPDATE identity_docs SET status = 'revoked', decided_at = NOW() WHERE person_id = $1 AND status = 'approved'`, personID); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `UPDATE interests SET status = 'withdrawn', responded_at = NOW()
WHERE status = 'pending' AND from_profile_id = (SELECT id FROM profiles WHERE person_id = $1)`, personID); err != nil {
			return err
		}
		return adminlog.Record(ctx, tx, admin, "revoke_verification", "person", personID, map[string]any{"note": note})
	})
}
