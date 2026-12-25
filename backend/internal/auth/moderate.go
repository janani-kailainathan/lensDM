package auth

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/adminlog"
)

// Mistakes an administrator can make.
var (
	ErrNoAccount  = errors.New("no such account")
	ErrNoReason   = errors.New("write why")
	ErrSameStatus = errors.New("the account already has this status")
)

// SetStatus makes an account active, suspended or banned. A ban also blocks its
// logins, and with banDocuments its approved ID, from ever returning. Leave
// that off when the ID belongs to an impersonated person.
func (s *Service) SetStatus(ctx context.Context, admin, accountID, status, reason string, banDocuments bool) error {
	if strings.TrimSpace(reason) == "" {
		return ErrNoReason
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var personID, old string
		err := tx.QueryRow(ctx, `SELECT person_id::text, status FROM accounts WHERE id = $1 FOR UPDATE`, accountID).Scan(&personID, &old)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNoAccount
		}
		if err != nil {
			return err
		}
		if old == status {
			return ErrSameStatus
		}
		if _, err := tx.Exec(ctx, `UPDATE accounts SET status = $2 WHERE id = $1`, accountID, status); err != nil {
			return err
		}
		logins, err := s.loginHashes(ctx, tx, accountID)
		if err != nil {
			return err
		}
		if status == "banned" {
			for _, l := range logins {
				if _, err := tx.Exec(ctx, `INSERT INTO banned_identifiers (type, value_hash, reason) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING`,
					l.kind, l.hash, reason); err != nil {
					return err
				}
			}
			if banDocuments {
				if _, err := tx.Exec(ctx, `INSERT INTO banned_identifiers (type, value_hash, reason)
SELECT type, number_hash, $2 FROM identity_docs WHERE person_id = $1 AND status = 'approved' ON CONFLICT DO NOTHING`, personID, reason); err != nil {
					return err
				}
			}
			if _, err := tx.Exec(ctx, `UPDATE matches SET ended_at = NOW(), end_reason = 'ban'
WHERE ended_at IS NULL AND EXISTS (SELECT 1 FROM profiles p WHERE p.person_id = $1 AND p.id IN (profile_a_id, profile_b_id))`, personID); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `UPDATE interests SET status = 'withdrawn', responded_at = NOW()
WHERE status = 'pending' AND from_profile_id = (SELECT id FROM profiles WHERE person_id = $1)`, personID); err != nil {
				return err
			}
		} else if old == "banned" {
			for _, l := range logins {
				if _, err := tx.Exec(ctx, `DELETE FROM banned_identifiers WHERE type = $1 AND value_hash = $2`, l.kind, l.hash); err != nil {
					return err
				}
			}
			if _, err := tx.Exec(ctx, `DELETE FROM banned_identifiers b USING identity_docs d
WHERE d.person_id = $1 AND d.status = 'approved' AND b.type = d.type AND b.value_hash = d.number_hash`, personID); err != nil {
				return err
			}
		}
		return adminlog.Record(ctx, tx, admin, "account_"+status, "account", accountID,
			map[string]any{"was": old, "reason": reason, "documents_banned": status == "banned" && banDocuments})
	})
}

type loginHash struct {
	kind string
	hash []byte
}

func (s *Service) loginHashes(ctx context.Context, tx pgx.Tx, accountID string) ([]loginHash, error) {
	rows, err := tx.Query(ctx, `SELECT type, value FROM login_methods WHERE account_id = $1`, accountID)
	if err != nil {
		return nil, err
	}
	var out []loginHash
	var kind, value string
	_, err = pgx.ForEachRow(rows, []any{&kind, &value}, func() error {
		out = append(out, loginHash{kind, s.hasher.Hash(kind, value)})
		return nil
	})
	return out, err
}
