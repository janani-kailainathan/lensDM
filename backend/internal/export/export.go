// Package export gives people a copy of their data, as one web page that opens
// on any phone or computer.
package export

import (
	"bytes"
	"context"
	_ "embed"
	"errors"
	"fmt"
	"html/template"
	"log/slog"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/storage"
)

//go:embed page.html
var pageHTML string

var page = template.Must(template.New("page").Parse(pageHTML))

// Service makes the copies.
type Service struct {
	pool    *pgxpool.Pool
	uploads *storage.Uploads
	logger  *slog.Logger
	busy    chan struct{} // so that many at once can't slow down everybody else
}

// New returns a Service.
func New(pool *pgxpool.Pool, uploads *storage.Uploads, logger *slog.Logger) *Service {
	return &Service{pool, uploads, logger, make(chan struct{}, 2)}
}

// section is one heading of the page. Its query gets the account ID, the person
// ID and the profile ID, and names its columns as people read them. Columns in
// links hold the keys of files.
type section struct {
	title string
	sql   string
	links map[string]storage.Bucket
}

// The WITH names the parameters, so that each query uses the ones it needs.
const me = `WITH me AS (SELECT $1::uuid AS account, $2::uuid AS person, $3::uuid AS profile) `

var sections = []section{
	{title: "Account", sql: `
SELECT a.created_at AS "Created", a.status AS "Status", a.trial_ends_at AS "Free month until", a.plan_until AS "Plan until"
FROM accounts a, me WHERE a.id = me.account`},
	{title: "Ways to sign in", sql: `
SELECT initcap(l.type) AS "Sign in with", l.value AS "Their ID for you", l.email AS "Email", l.created_at AS "Added"
FROM login_methods l, me WHERE l.account_id = me.account ORDER BY l.created_at`},
	{title: "Phones signed in", sql: `
SELECT s.created_at AS "Signed in", s.last_used_at AS "Last used", d.platform AS "Notifications sent to"
FROM me JOIN sessions s ON s.account_id = me.account LEFT JOIN devices d ON d.session_id = s.id ORDER BY s.created_at`},
	{title: "Payments", sql: `
SELECT s.plan AS "Plan", s.source AS "Paid through", s.external_id AS "Subscription", s.transaction_id AS "Latest payment",
       s.created_at AS "Started", s.expires_at AS "Paid until", s.renews AS "Renews", s.refunded_at AS "Refunded"
FROM subscriptions s, me WHERE s.account_id = me.account ORDER BY s.created_at`},
	{title: "Profile", sql: `
SELECT p.handle AS "Username", p.first_name AS "First name", p.last_name AS "Last name", p.date_of_birth AS "Date of birth",
       d.gender AS "Gender", d.height_cm AS "Height in cm", d.community AS "Community", d.mother_tongue AS "Mother tongue",
       d.education AS "Education", d.job AS "Profession", d.city AS "City", d.bio AS "About me", p.status AS "Status",
       p.created_at AS "Created", d.updated_at AS "Changed"
FROM me JOIN profiles p ON p.id = me.profile JOIN profile_details d ON d.profile_id = p.id`},
	{title: "Profile photos", links: map[string]storage.Bucket{"Photo": storage.Media}, sql: `
SELECT ph.object_key AS "Photo", ph.created_at AS "Added"
FROM profile_photos ph, me WHERE ph.profile_id = me.profile ORDER BY ph.position`},
	{title: "ID check", sql: `
SELECT pe.verified_at AS "Verified", pe.legal_name AS "Name on the ID", pe.date_of_birth AS "Date of birth on the ID"
FROM people pe, me WHERE pe.id = me.person AND pe.verified_at IS NOT NULL`},
	{title: "ID check requests", sql: `
SELECT v.created_at AS "Sent", d.type AS "Document", d.country AS "Country", v.status AS "Status",
       v.decision_reason AS "Reason", v.reviewed_at AS "Checked", v.files_deleted_at AS "Pictures and video erased"
FROM me JOIN verification_requests v ON v.person_id = me.person JOIN identity_docs d ON d.id = v.identity_doc_id ORDER BY v.created_at`},
	{title: "Who you hope to meet", sql: `
SELECT pr.seeking AS "Looking for", pr.min_age AS "Youngest age", pr.max_age AS "Oldest age", pr.communities AS "Communities",
       pr.preferred_engines AS "Horoscope systems", NULLIF(pr.dealbreakers::text, '{}') AS "Horoscope rules", pr.numerology_system AS "Numerology system"
FROM partner_preferences pr, me WHERE pr.profile_id = me.profile`},
	{title: "Settings", sql: `
SELECT s.language AS "Language", s.visible_to AS "Profile visible to", s.notify_interests AS "Notifications about interests",
       s.notify_messages AS "Notifications about messages", s.contact_from AS "Interest requests from", s.show_activity AS "Matches see when I was active",
       s.hidden_words AS "Hidden words", s.quiet_hours AS "No sound at night", s.time_zone AS "Time zone"
FROM settings s, me WHERE s.profile_id = me.profile`},
	{title: "Birth details", sql: `
SELECT b.name_at_birth AS "Name at birth", b.birth_time::text AS "Time of birth", b.birth_place AS "Place of birth",
       b.timezone AS "Time zone", b.latitude AS "Latitude", b.longitude AS "Longitude", b.visible_to AS "Chart visible to"
FROM birth_details b, me WHERE b.profile_id = me.profile`},
	{title: "Horoscope charts, as our computers store them", sql: `
SELECT c.vakya::text AS "Vakya", c.thirukanitham::text AS "Thirukanitham", c.western::text AS "Astrology", c.numerology::text AS "Numerology"
FROM charts c, me WHERE c.profile_id = me.profile`},
	{title: "Posts", links: map[string]storage.Bucket{"Photos": storage.Media, "Sound": storage.Media}, sql: `
SELECT po.created_at AS "Posted", po.caption AS "Caption",
       ARRAY(SELECT object_key FROM post_media WHERE post_id = po.id ORDER BY position) AS "Photos", po.audio_key AS "Sound",
       po.hidden_at AS "Hidden by us"
FROM posts po, me WHERE po.profile_id = me.profile ORDER BY po.created_at`},
	{title: "Reactions to posts", sql: `
SELECT l.created_at AS "When", l.reaction AS "Reaction", '@' || p.handle AS "Post by"
FROM me JOIN likes l ON l.profile_id = me.profile JOIN posts po ON po.id = l.post_id JOIN profiles p ON p.id = po.profile_id ORDER BY l.created_at`},
	{title: "People you follow", sql: `
SELECT '@' || p.handle AS "Username", f.created_at AS "Since"
FROM me JOIN follows f ON f.follower_profile_id = me.profile JOIN profiles p ON p.id = f.followed_profile_id ORDER BY f.created_at`},
	{title: "Posts you saved", sql: `
SELECT s.created_at AS "When", '@' || p.handle AS "Post by"
FROM me JOIN saved_posts s ON s.profile_id = me.profile JOIN posts po ON po.id = s.post_id JOIN profiles p ON p.id = po.profile_id ORDER BY s.created_at`},
	{title: "People whose posts you don't want in your feed", sql: `
SELECT '@' || p.handle AS "Username", m.created_at AS "Since"
FROM me JOIN muted_profiles m ON m.profile_id = me.profile JOIN profiles p ON p.id = m.muted_profile_id ORDER BY m.created_at`},
	{title: "Interests", sql: `
SELECT CASE WHEN i.from_profile_id = me.profile THEN 'To' ELSE 'From' END || ' @' || p.handle AS "Interest",
       i.status AS "Status", i.created_at AS "Sent", i.responded_at AS "Answered"
FROM me JOIN interests i ON me.profile IN (i.from_profile_id, i.to_profile_id)
JOIN profiles p ON p.id = CASE WHEN i.from_profile_id = me.profile THEN i.to_profile_id ELSE i.from_profile_id END ORDER BY i.created_at`},
	{title: "Matches", sql: `
SELECT '@' || p.handle AS "With", m.created_at AS "Since", m.ended_at AS "Ended", rm.read_at AS "You last read the chat"
FROM me JOIN matches m ON me.profile IN (m.profile_a_id, m.profile_b_id)
LEFT JOIN conversations c ON c.match_id = m.id LEFT JOIN read_markers rm ON rm.conversation_id = c.id AND rm.profile_id = me.profile
JOIN profiles p ON p.id = CASE WHEN m.profile_a_id = me.profile THEN m.profile_b_id ELSE m.profile_a_id END ORDER BY m.created_at`},
	{title: "Messages you sent", links: map[string]storage.Bucket{"Photo": storage.Chat}, sql: `
SELECT ms.created_at AS "When", '@' || p.handle AS "To", ms.body AS "Message", ms.object_key AS "Photo"
FROM me JOIN messages ms ON ms.sender_profile_id = me.profile AND ms.deleted_at IS NULL
JOIN conversations c ON c.id = ms.conversation_id JOIN matches m ON m.id = c.match_id
JOIN profiles p ON p.id = CASE WHEN m.profile_a_id = me.profile THEN m.profile_b_id ELSE m.profile_a_id END ORDER BY ms.created_at`},
	{title: "People you blocked", sql: `
SELECT '@' || p.handle AS "Username", b.created_at AS "Since"
FROM me JOIN blocks b ON b.blocker_profile_id = me.profile JOIN profiles p ON p.id = b.blocked_profile_id ORDER BY b.created_at`},
	{title: "Reports you made", sql: `
SELECT r.created_at AS "When", '@' || p.handle AS "About", r.reason AS "Reason", r.details AS "Details", r.status AS "Status"
FROM me JOIN reports r ON r.reporter_account_id = me.account JOIN profiles p ON p.id = r.profile_id ORDER BY r.created_at`},
}

type value struct{ Text, URL string }

type cell struct {
	Name   string
	Values []value
}

type table struct {
	Title string
	Rows  [][]cell
}

// ServeHTTP answers with the page. It needs auth.RequireSession only.
func (s *Service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	select {
	case s.busy <- struct{}{}:
		defer func() { <-s.busy }()
	default:
		httpx.Error(w, http.StatusTooManyRequests, auth.CodeRateLimited, "busy; try again in a moment")
		return
	}
	session := auth.CurrentSession(r.Context())
	tables, err := s.collect(r.Context(), session.AccountID, session.PersonID)
	var out bytes.Buffer
	if err == nil {
		err = page.Execute(&out, map[string]any{"Made": time.Now().UTC().Format(timeFormat), "Tables": tables})
	}
	if err != nil {
		s.logger.Error("copy of data failed", "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
		return
	}
	h := w.Header()
	h.Set("Content-Type", "text/html; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="lensDM data.html"`)
	h.Set("Cache-Control", "no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	_, _ = w.Write(out.Bytes()) // an error means that the app has gone
}

// collect reads everything at one moment, leaving out empty sections.
func (s *Service) collect(ctx context.Context, account, person string) ([]table, error) {
	var out []table
	err := pgx.BeginTxFunc(ctx, s.pool, pgx.TxOptions{IsoLevel: pgx.RepeatableRead, AccessMode: pgx.ReadOnly}, func(tx pgx.Tx) error {
		var profile *string // nil before sign-up is finished
		err := tx.QueryRow(ctx, `SELECT profile_id::text FROM profile_members WHERE account_id = $1 AND role = 'self'`, account).Scan(&profile)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		for _, sec := range sections {
			rows, err := tx.Query(ctx, me+sec.sql, account, person, profile)
			if err != nil {
				return fmt.Errorf("%s: %w", sec.title, err)
			}
			list, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) ([]cell, error) { return s.cells(ctx, sec, row) })
			if err != nil {
				return fmt.Errorf("%s: %w", sec.title, err)
			}
			if len(list) > 0 {
				out = append(out, table{sec.title, list})
			}
		}
		return nil
	})
	return out, err
}

const timeFormat = "2 January 2006, 15:04 UTC"

func (s *Service) cells(ctx context.Context, sec section, row pgx.CollectableRow) ([]cell, error) {
	raw, err := row.Values()
	if err != nil {
		return nil, err
	}
	var out []cell
	for i, f := range row.FieldDescriptions() {
		list, ok := raw[i].([]any)
		if !ok {
			list = []any{raw[i]}
		}
		c := cell{Name: f.Name}
		for _, x := range list {
			v := value{Text: text(x, f.DataTypeOID)}
			if v.Text == "" {
				continue
			}
			if bucket, ok := sec.links[f.Name]; ok {
				if v.URL, err = s.link(ctx, bucket, v.Text); err != nil {
					return nil, err
				}
				v.Text = "Open"
			}
			c.Values = append(c.Values, v)
		}
		if len(c.Values) > 0 {
			out = append(out, c)
		}
	}
	return out, nil
}

func (s *Service) link(ctx context.Context, b storage.Bucket, key string) (string, error) {
	if b == storage.Media {
		return s.uploads.PublicURL(key), nil
	}
	return s.uploads.LongPrivateURL(ctx, b, key)
}

func text(x any, oid uint32) string {
	switch x := x.(type) {
	case nil:
		return ""
	case time.Time:
		if oid == pgtype.DateOID {
			return x.Format("2 January 2006")
		}
		return x.UTC().Format(timeFormat)
	case bool:
		if x {
			return "Yes"
		}
		return "No"
	default:
		return fmt.Sprint(x)
	}
}
