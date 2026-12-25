package profile

import (
	"context"
	"errors"
	"slices"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/adminlog"
	"lensdm/internal/storage"
)

const (
	photoApproved = "approved"
	photoPending  = "pending"
)

// Photo is one of a person's own photos. The first is the main one.
type Photo struct {
	ID     string `json:"id"`
	URL    string `json:"url"`
	Status string `json:"status"` // others see only approved photos
}

func (s *Service) photos(ctx context.Context, db querier, profileID string) ([]Photo, error) {
	out := []Photo{}
	rows, err := db.Query(ctx, `
SELECT id::text, object_key, status FROM profile_photos
WHERE profile_id = $1 AND status <> 'rejected' ORDER BY position, created_at, id`, profileID)
	if err != nil {
		return nil, err
	}
	var p Photo
	var key string
	_, err = pgx.ForEachRow(rows, []any{&p.ID, &key, &p.Status}, func() error {
		p.URL = s.uploads.PublicURL(key)
		out = append(out, p)
		return nil
	})
	return out, err
}

// changePhotos runs change while no other photo change can, then returns the
// new list.
func (s *Service) changePhotos(ctx context.Context, profileID string, change func(tx pgx.Tx) error) (out []Photo, err error) {
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT 1 FROM profiles WHERE id = $1 FOR UPDATE`, profileID); err != nil {
			return err
		}
		if err := change(tx); err != nil {
			return err
		}
		out, err = s.photos(ctx, tx, profileID)
		return err
	})
	return out, err
}

// AddPhoto puts an uploaded photo at the end. A verified person's new photo
// waits for review, or they could switch to someone else's pictures.
func (s *Service) AddPhoto(ctx context.Context, accountID, profileID, uploadID string) ([]Photo, error) {
	if err := s.uploads.Check(ctx, accountID, uploadID, storage.ProfilePhoto); err != nil {
		return nil, err
	}
	return s.changePhotos(ctx, profileID, func(tx pgx.Tx) error {
		var count, next int
		if err := tx.QueryRow(ctx, `SELECT count(*) FILTER (WHERE status <> 'rejected'), COALESCE(max(position) + 1, 0)
FROM profile_photos WHERE profile_id = $1`, profileID).Scan(&count, &next); err != nil {
			return err
		}
		if count >= maxPhotos {
			return errPhotoLimit
		}
		key, err := s.uploads.Attach(ctx, tx, accountID, uploadID)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `
INSERT INTO profile_photos (profile_id, object_key, position, status)
SELECT p.id, $2, $3, CASE WHEN pe.verified_at IS NULL THEN 'approved' ELSE 'pending' END
FROM profiles p JOIN people pe ON pe.id = p.person_id WHERE p.id = $1`, profileID, key, next)
		return err
	})
}

// RemovePhoto deletes a photo.
func (s *Service) RemovePhoto(ctx context.Context, profileID, photoID string) ([]Photo, error) {
	return s.changePhotos(ctx, profileID, func(tx pgx.Tx) error {
		var key string
		err := tx.QueryRow(ctx, `DELETE FROM profile_photos WHERE id = $1 AND profile_id = $2 RETURNING object_key`, photoID, profileID).Scan(&key)
		if err != nil {
			return notFound(err)
		}
		return s.uploads.Detach(ctx, tx, storage.Media, key)
	})
}

// OrderPhotos sets the order. ids must be exactly the current photos.
func (s *Service) OrderPhotos(ctx context.Context, profileID string, ids []string) ([]Photo, error) {
	return s.changePhotos(ctx, profileID, func(tx pgx.Tx) error {
		current, err := s.photos(ctx, tx, profileID)
		if err != nil {
			return err
		}
		have := make([]string, len(current))
		for i, p := range current {
			have[i] = p.ID
		}
		want := slices.Clone(ids)
		slices.Sort(have)
		slices.Sort(want)
		if !slices.Equal(have, want) {
			return invalid("photo_ids must list each of your photos once")
		}
		// Move everything out of the way first: positions are unique.
		if _, err := tx.Exec(ctx, `UPDATE profile_photos SET position = position + 10000 WHERE profile_id = $1`, profileID); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `
UPDATE profile_photos ph SET position = o.n - 1
FROM unnest($2::uuid[]) WITH ORDINALITY AS o(id, n) WHERE ph.id = o.id AND ph.profile_id = $1`, profileID, ids)
		return err
	})
}

// PendingPhoto is a new photo of a verified person, with one that was already
// approved to compare it with.
type PendingPhoto struct {
	ID, URL, AccountID, FirstName, Handle string
	CompareURL                            string // empty if there is none
}

// PendingPhotos returns the photos waiting for review, oldest first.
func (s *Service) PendingPhotos(ctx context.Context) ([]PendingPhoto, error) {
	rows, err := s.pool.Query(ctx, `
SELECT ph.id::text, ph.object_key, m.account_id::text, p.first_name, p.handle,
       COALESCE((SELECT o.object_key FROM profile_photos o WHERE o.profile_id = p.id AND o.status = 'approved' ORDER BY o.position LIMIT 1), '')
FROM profile_photos ph JOIN profiles p ON p.id = ph.profile_id JOIN profile_members m ON m.profile_id = p.id AND m.role = 'self'
WHERE ph.status = 'pending' ORDER BY ph.created_at LIMIT 100`)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, pgx.RowToStructByPos[PendingPhoto])
	for i := range out {
		out[i].URL = s.uploads.PublicURL(out[i].URL)
		if out[i].CompareURL != "" {
			out[i].CompareURL = s.uploads.PublicURL(out[i].CompareURL)
		}
	}
	return out, err
}

// ReviewPhoto shows a photo to others or removes it. It does nothing if the
// owner already deleted the photo.
func (s *Service) ReviewPhoto(ctx context.Context, admin, photoID string, approve bool) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var profileID, key string
		sql, action := `DELETE FROM profile_photos WHERE id = $1 RETURNING profile_id::text, object_key`, "remove_photo"
		if approve {
			sql, action = `UPDATE profile_photos SET status = 'approved' WHERE id = $1 AND status = 'pending' RETURNING profile_id::text, object_key`, "approve_photo"
		}
		err := tx.QueryRow(ctx, sql, photoID).Scan(&profileID, &key)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		if !approve {
			if err := s.uploads.Detach(ctx, tx, storage.Media, key); err != nil {
				return err
			}
		}
		return adminlog.Record(ctx, tx, admin, action, "profile", profileID, map[string]any{"photo": photoID})
	})
}
