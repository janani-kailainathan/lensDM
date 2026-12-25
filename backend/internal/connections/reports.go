package connections

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"lensdm/internal/adminlog"
	"lensdm/internal/storage"
)

const reportsPerDay = 20

var reportReasons = []string{"impersonation", "inappropriate", "harassment", "scam", "underage", "other"}

// ReportInput is the body of POST /v1/reports.
type ReportInput struct {
	ProfileID string `json:"profile_id"`
	PostID    string `json:"post_id"`    // optional
	MessageID string `json:"message_id"` // optional: one I received from them
	Reason    string `json:"reason"`
	Details   string `json:"details"`
}

// Report tells administrators about someone. It works for people the reporter
// can no longer see, because they may have been blocked or unmatched since.
func (s *Service) Report(ctx context.Context, accountID, me string, in ReportInput) error {
	in.Details = strings.TrimSpace(in.Details)
	switch {
	case in.ProfileID == me:
		return invalid("choose someone else")
	case in.PostID != "" && in.MessageID != "":
		return invalid("send post_id or message_id, not both")
	case !slices.Contains(reportReasons, in.Reason):
		return invalid("reason must be one of %s", strings.Join(reportReasons, ", "))
	case utf8.RuneCountInString(in.Details) > 1000 || strings.ContainsRune(in.Details, 0):
		return invalid("details must be at most 1000 characters")
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT 1 FROM accounts WHERE id = $1 FOR UPDATE`, accountID); err != nil {
			return err
		}
		var exists bool
		var today int
		if err := tx.QueryRow(ctx, `
SELECT EXISTS (SELECT 1 FROM profiles WHERE id = $2) AND ($3 = '' OR EXISTS (SELECT 1 FROM posts WHERE id::text = $3 AND profile_id = $2))
       AND ($4 = '' OR EXISTS (SELECT 1 FROM messages g JOIN conversations c ON c.id = g.conversation_id JOIN matches m ON m.id = c.match_id
           WHERE g.id::text = $4 AND g.sender_profile_id = $2 AND $5 IN (m.profile_a_id, m.profile_b_id))),
       (SELECT count(*) FROM reports WHERE reporter_account_id = $1 AND created_at > NOW() - INTERVAL '1 day')`,
			accountID, in.ProfileID, in.PostID, in.MessageID, me).Scan(&exists, &today); err != nil {
			return err
		}
		if !exists {
			return errNotFound
		}
		if today >= reportsPerDay {
			return errDailyLimit
		}
		_, err := tx.Exec(ctx, `INSERT INTO reports (reporter_account_id, profile_id, post_id, message_id, reason, details)
VALUES ($1, $2, NULLIF($3, '')::uuid, NULLIF($4, '')::uuid, $5, $6) ON CONFLICT DO NOTHING`,
			accountID, in.ProfileID, in.PostID, in.MessageID, in.Reason, in.Details)
		return err
	})
}

// OpenReport is a report on the admin website.
type OpenReport struct {
	ID, Reason, Details               string
	CreatedAt                         time.Time
	AccountID, FirstName, Handle      string // who was reported
	AccountStatus                     string
	Verified                          bool
	Others                            int    // other open reports about them
	ReporterAccountID, ReporterHandle string // empty if they left
	ReporterDismissed                 int    // how many of their reports were dismissed before
	PostID, Caption                   string
	PostHidden                        bool
	Photos                            []string
	MessageID, Message                string
	MessagePhoto                      *string
}

// OpenReports returns what needs a decision. The most harmful come first:
// possible children, then impersonation by someone we have not verified.
func (s *Service) OpenReports(ctx context.Context) ([]OpenReport, error) {
	rows, err := s.pool.Query(ctx, `
SELECT r.id::text, r.reason, r.details, r.created_at, a.id::text, p.first_name, p.handle, a.status, pe.verified_at IS NOT NULL,
       (SELECT count(*) - 1 FROM reports o WHERE o.profile_id = p.id AND o.status = 'open'),
       COALESCE(r.reporter_account_id::text, ''),
       COALESCE((SELECT rp.handle FROM profile_members rm JOIN profiles rp ON rp.id = rm.profile_id WHERE rm.account_id = r.reporter_account_id AND rm.role = 'self'), ''),
       (SELECT count(*) FROM reports o WHERE o.reporter_account_id = r.reporter_account_id AND o.status = 'dismissed'),
       COALESCE(po.id::text, ''), COALESCE(po.caption, ''), po.hidden_at IS NOT NULL,
       ARRAY(SELECT object_key FROM post_media WHERE post_id = po.id ORDER BY position),
       COALESCE(g.id::text, ''), COALESCE(g.body, ''), g.object_key
FROM reports r JOIN profiles p ON p.id = r.profile_id JOIN people pe ON pe.id = p.person_id
JOIN accounts a ON a.person_id = pe.id LEFT JOIN posts po ON po.id = r.post_id LEFT JOIN messages g ON g.id = r.message_id
WHERE r.status = 'open'
ORDER BY r.reason = 'underage' DESC, (r.reason = 'impersonation' AND pe.verified_at IS NULL) DESC, r.created_at LIMIT 100`)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, pgx.RowToStructByPos[OpenReport])
	for i := range out {
		for j, key := range out[i].Photos {
			out[i].Photos[j] = s.uploads.PublicURL(key)
		}
		if key := out[i].MessagePhoto; key != nil {
			if *key, err = s.uploads.PrivateURL(ctx, storage.Chat, *key); err != nil {
				return nil, err
			}
		}
	}
	return out, err
}

// CountOpenReports says how many reports wait.
func (s *Service) CountOpenReports(ctx context.Context) (n int, err error) {
	err = s.pool.QueryRow(ctx, `SELECT count(*) FROM reports WHERE status = 'open'`).Scan(&n)
	return n, err
}

// Resolve closes a report. actioned means that something was done about it.
func (s *Service) Resolve(ctx context.Context, admin, id string, actioned bool) error {
	status := "dismissed"
	if actioned {
		status = "actioned"
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var profileID string
		err := tx.QueryRow(ctx, `UPDATE reports SET status = $2, resolved_at = NOW() WHERE id = $1 AND status = 'open' RETURNING profile_id::text`, id, status).Scan(&profileID)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // already closed
		}
		if err != nil {
			return err
		}
		return adminlog.Record(ctx, tx, admin, "report_"+status, "profile", profileID, map[string]any{"report": id})
	})
}
