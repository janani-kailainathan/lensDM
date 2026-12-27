package connections

import (
	"context"
	"errors"
	"net/mail"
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

// MyReport is a report as the person who made it sees it.
type MyReport struct {
	ID        string    `json:"id"`
	Handle    string    `json:"handle"`
	FirstName string    `json:"first_name"`
	About     string    `json:"about"` // profile, post or message
	Reason    string    `json:"reason"`
	Status    string    `json:"status"` // open, actioned or dismissed
	CreatedAt time.Time `json:"created_at"`
}

// MyReportList is everything one person reported, newest first.
type MyReportList struct {
	Reports []MyReport `json:"reports"`
}

// MyReports lists the newest reports of an account.
func (s *Service) MyReports(ctx context.Context, accountID string) (MyReportList, error) {
	rows, err := s.pool.Query(ctx, `
SELECT r.id::text, p.handle, p.first_name,
       CASE WHEN r.post_id IS NOT NULL THEN 'post' WHEN r.message_id IS NOT NULL THEN 'message' ELSE 'profile' END,
       r.reason, r.status, r.created_at
FROM reports r JOIN profiles p ON p.id = r.profile_id WHERE r.reporter_account_id = $1 ORDER BY r.created_at DESC, r.id LIMIT 200`, accountID)
	if err != nil {
		return MyReportList{}, err
	}
	list, err := pgx.AppendRows([]MyReport{}, rows, pgx.RowToStructByPos[MyReport])
	for i := range list {
		list[i].CreatedAt = list[i].CreatedAt.UTC()
	}
	return MyReportList{list}, err
}

// PublicReport comes from the website, from someone who may have no account.
type PublicReport struct{ Handle, Reason, Details, Email string }

// Problem is a mistake in a PublicReport, in words for the person.
type Problem string

func (p Problem) Error() string { return string(p) }

// A limit for everyone together, so that robots cannot fill the database.
const publicReportsPerDay = 500

// ReportPublicly saves a report from the website.
func (s *Service) ReportPublicly(ctx context.Context, in PublicReport) error {
	in.Handle = strings.ToLower(strings.TrimPrefix(strings.TrimSpace(in.Handle), "@"))
	in.Details, in.Email = strings.TrimSpace(in.Details), strings.TrimSpace(in.Email)
	address, err := mail.ParseAddress(in.Email)
	switch {
	case strings.ContainsRune(in.Handle+in.Details+in.Email, 0) || !utf8.ValidString(in.Handle+in.Details+in.Email):
		return Problem("The form contains characters we cannot read.")
	case in.Handle == "":
		return Problem("Write the username of the profile.")
	case !slices.Contains(reportReasons, in.Reason):
		return Problem("Choose what is wrong.")
	case in.Details == "" || utf8.RuneCountInString(in.Details) > 1000:
		return Problem("Tell us more, in at most 1000 characters.")
	case err != nil || address.Address != in.Email || len(in.Email) > 200:
		return Problem("Check your email address.")
	}
	var profileID string
	var today int
	err = s.pool.QueryRow(ctx, `
SELECT id::text, (SELECT count(*) FROM reports WHERE reporter_email IS NOT NULL AND created_at > NOW() - INTERVAL '1 day')
FROM profiles WHERE handle IN ($1, $1 || '.lens') ORDER BY handle = $1 DESC LIMIT 1`, in.Handle).Scan(&profileID, &today)
	if errors.Is(err, pgx.ErrNoRows) {
		return Problem("There is no profile with this username. Check the spelling.")
	}
	if err != nil {
		return err
	}
	if today >= publicReportsPerDay {
		return Problem("We cannot take more reports today. Please try again tomorrow.")
	}
	_, err = s.pool.Exec(ctx, `INSERT INTO reports (reporter_email, profile_id, reason, details) VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
		in.Email, profileID, in.Reason, in.Details)
	return err
}

// CleanUp erases email addresses 30 days after their report was closed.
func (s *Service) CleanUp(ctx context.Context) error {
	_, err := s.pool.Exec(ctx, `UPDATE reports SET reporter_email = NULL WHERE reporter_email IS NOT NULL AND resolved_at < NOW() - INTERVAL '30 days'`)
	return err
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
	ReporterEmail                     string // if they used the website; nobody checked that it is theirs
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
       COALESCE(r.reporter_email, ''),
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
