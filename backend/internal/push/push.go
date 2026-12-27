// Package push sends notifications to phones. They name the other person by
// first name and never contain the text of a message, because they appear on
// locked screens.
package push

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"regexp"
	"slices"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/jobs"
)

// Job is the kind of a push job.
const Job = "push"

// Kind says what a notification is about.
type Kind string

// Kinds of notification.
const (
	Message  Kind = "message"  // about a message
	Interest Kind = "interest" // about a received request
	Match    Kind = "match"    // about a match, for the person who asked
)

// texts by language. %s is a first name.
var texts = map[Kind]map[string]string{
	Message: {
		"en": "New message from %s",
		"si": "%s වෙතින් නව පණිවිඩයක්",
		"ta": "%s இடமிருந்து புதிய செய்தி",
	},
	Interest: {
		"en": "%s sent you an interest request",
		"si": "%s ඔබට කැමැත්ත දැක්වීමේ ඉල්ලීමක් එවා ඇත",
		"ta": "%s உங்களுக்கு விருப்பக் கோரிக்கை அனுப்பியுள்ளார்",
	},
	Match: {
		"en": "%s accepted your request. You can chat now",
		"si": "%s ඔබගේ ඉල්ලීම පිළිගෙන ඇත. දැන් ඔබට කතාබස් කළ හැක",
		"ta": "%s உங்கள் கோரிக்கையை ஏற்றுக்கொண்டார். இப்போது நீங்கள் உரையாடலாம்",
	},
}

// Service keeps device tokens and sends notifications.
type Service struct {
	pool   *pgxpool.Pool
	logger *slog.Logger
	apple  *apns // nil = off
	appIDs []string
	wake   func()
}

// New returns a Service. Without a key it sends nothing (dev only). appIDs are
// our apps' bundle IDs.
func New(pool *pgxpool.Pool, logger *slog.Logger, key *Key, appIDs []string) (*Service, error) {
	s := &Service{pool: pool, logger: logger, appIDs: appIDs, wake: func() {}}
	if key != nil {
		var err error
		if s.apple, err = newAPNs(*key); err != nil {
			return nil, err
		}
	}
	return s, nil
}

// OnEnqueue sets what Wake calls. Call it before serving.
func (s *Service) OnEnqueue(wake func()) { s.wake = wake }

type payload struct {
	Kind Kind   `json:"kind"`
	ID   string `json:"id"` // of the message, interest or match
}

// Enqueue plans a notification in the transaction that caused it. Call Wake
// after the commit.
func (s *Service) Enqueue(ctx context.Context, tx pgx.Tx, kind Kind, id string) error {
	if s.apple == nil {
		return nil
	}
	return jobs.Enqueue(ctx, tx, Job, payload{kind, id})
}

// Wake sends what was planned.
func (s *Service) Wake() { s.wake() }

// Who gets a notification, and about whom. No row means that it is no longer
// needed: read, answered, ended, hidden or switched off.
var lookups = map[Kind]string{
	Message: `
SELECT me.id::text, o.first_name, st.language, st.quiet_hours, st.time_zone, c.id::text, c.id::text
FROM messages g JOIN conversations c ON c.id = g.conversation_id JOIN matches m ON m.id = c.match_id AND m.ended_at IS NULL
JOIN profiles o ON o.id = g.sender_profile_id
JOIN profiles me ON me.id = CASE WHEN m.profile_a_id = o.id THEN m.profile_b_id ELSE m.profile_a_id END
JOIN settings st ON st.profile_id = me.id AND st.notify_messages
WHERE g.id = $1 AND profile_visible(me.id, o.id)
  AND NOT EXISTS (SELECT 1 FROM read_markers r WHERE r.conversation_id = c.id AND r.profile_id = me.id AND r.read_at >= g.created_at)`,
	Interest: `
SELECT me.id::text, o.first_name, st.language, st.quiet_hours, st.time_zone, i.id::text, ''
FROM interests i JOIN profiles o ON o.id = i.from_profile_id JOIN profiles me ON me.id = i.to_profile_id
JOIN settings st ON st.profile_id = me.id AND st.notify_interests
WHERE i.id = $1 AND i.status = 'pending' AND profile_visible(me.id, o.id)`,
	Match: `
SELECT me.id::text, o.first_name, st.language, st.quiet_hours, st.time_zone, m.id::text, c.id::text
FROM matches m JOIN conversations c ON c.match_id = m.id JOIN interests i ON i.id = m.interest_id
JOIN profiles me ON me.id = i.from_profile_id JOIN profiles o ON o.id = i.to_profile_id
JOIN settings st ON st.profile_id = me.id AND st.notify_interests
WHERE m.id = $1 AND m.ended_at IS NULL AND profile_visible(me.id, o.id)`,
}

// The number on the app's icon: unread chats and requests to answer.
const badgeSQL = `
SELECT (SELECT count(*) FROM matches m JOIN conversations c ON c.match_id = m.id
        WHERE m.ended_at IS NULL AND $1 IN (m.profile_a_id, m.profile_b_id) AND unread_messages(c.id, $1) > 0
          AND profile_visible($1, CASE WHEN m.profile_a_id = $1 THEN m.profile_b_id ELSE m.profile_a_id END))
     + (SELECT count(*) FROM interests i WHERE i.to_profile_id = $1 AND i.status = 'pending' AND profile_visible($1, i.from_profile_id))`

type alert struct {
	Aps struct {
		Alert    map[string]string `json:"alert"`
		Badge    int               `json:"badge"`
		Sound    string            `json:"sound,omitempty"`
		Level    string            `json:"interruption-level,omitempty"`
		ThreadID string            `json:"thread-id"`
	} `json:"aps"`
	Type           Kind   `json:"type"`
	ConversationID string `json:"conversation_id,omitempty"`
}

// isNight says whether it is between 22:00 and 7:00 in this time zone.
func isNight(now time.Time, zone string) bool {
	l, err := time.LoadLocation(zone)
	if err != nil {
		return false
	}
	hour := now.In(l).Hour()
	return hour >= 22 || hour < 7
}

// Run sends one planned notification. It is a jobs.Handler. After a failure it
// runs again for all of the person's devices; the collapse ID makes the repeat
// replace the first notification.
func (s *Service) Run(ctx context.Context, raw json.RawMessage) error {
	var p payload
	if err := json.Unmarshal(raw, &p); err != nil {
		return err
	}
	if s.apple == nil {
		return nil
	}
	sql, ok := lookups[p.Kind]
	if !ok {
		return fmt.Errorf("unknown push kind %q", p.Kind)
	}
	var me, name, language, zone, thread, conversation string
	var quiet bool
	err := s.pool.QueryRow(ctx, sql, p.ID).Scan(&me, &name, &language, &quiet, &zone, &thread, &conversation)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	rows, err := s.pool.Query(ctx, `
SELECT d.id::text, d.push_token, d.app_id, d.sandbox
FROM devices d JOIN sessions s ON s.id = d.session_id AND s.expires_at > NOW()
JOIN accounts a ON a.id = s.account_id AND a.status = 'active'
JOIN profile_members pm ON pm.account_id = a.id AND pm.role = 'self'
WHERE pm.profile_id = $1 AND d.platform = 'ios'`, me)
	if err != nil {
		return err
	}
	devices, err := pgx.CollectRows(rows, pgx.RowToStructByPos[device])
	if err != nil || len(devices) == 0 {
		return err
	}
	out := alert{Type: p.Kind, ConversationID: conversation}
	if err := s.pool.QueryRow(ctx, badgeSQL, me).Scan(&out.Aps.Badge); err != nil {
		return err
	}
	if language == "mul" { // only its horoscope words are not English
		language = "en"
	}
	out.Aps.Alert = map[string]string{"body": fmt.Sprintf(texts[p.Kind][language], name)}
	out.Aps.Sound, out.Aps.ThreadID = "default", thread
	if quiet && isNight(time.Now(), zone) { // on the lock screen, without sound or light
		out.Aps.Sound, out.Aps.Level = "", "passive"
	}
	body, err := json.Marshal(out)
	if err != nil {
		return err
	}
	var errs []error
	for _, d := range devices {
		err := s.apple.send(ctx, d, thread, body)
		if errors.Is(err, errGone) {
			s.logger.Info("device removed", "reason", err)
			// Only this token: the app may have registered a new one meanwhile.
			_, err = s.pool.Exec(ctx, `DELETE FROM devices WHERE id = $1 AND push_token = $2`, d.ID, d.Token)
		}
		errs = append(errs, err)
	}
	return errors.Join(errs...)
}

// Device is the body of PUT /v1/me/device.
type Device struct {
	PushToken string `json:"push_token"` // hexadecimal
	AppID     string `json:"app_id"`     // the app's bundle ID
	Sandbox   bool   `json:"sandbox"`    // true when installed from Xcode
}

var tokenPattern = regexp.MustCompile(`^[0-9a-f]{64,200}$`)

// Register remembers where to send this session's notifications. Signing out
// forgets it.
func (s *Service) Register(ctx context.Context, sessionID string, d Device) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		// The same phone, signed in again.
		if _, err := tx.Exec(ctx, `DELETE FROM devices WHERE push_token = $1 AND session_id <> $2`, d.PushToken, sessionID); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `
INSERT INTO devices (session_id, platform, push_token, app_id, sandbox) VALUES ($1, 'ios', $2, $3, $4)
ON CONFLICT (session_id) DO UPDATE SET push_token = $2, app_id = $3, sandbox = $4, updated_at = NOW()`,
			sessionID, d.PushToken, d.AppID, d.Sandbox)
		return err
	})
}

// Routes mounts the endpoints on r, which must require an active session.
func (s *Service) Routes(r chi.Router) {
	r.Put("/me/device", func(w http.ResponseWriter, r *http.Request) {
		var d Device
		if err := httpx.DecodeJSON(w, r, &d); err != nil {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
			return
		}
		d.PushToken = strings.ToLower(d.PushToken)
		if !tokenPattern.MatchString(d.PushToken) || !slices.Contains(s.appIDs, d.AppID) {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, "push_token must be hexadecimal and app_id one of our apps")
			return
		}
		s.done(w, r, s.Register(r.Context(), auth.CurrentSession(r.Context()).ID, d))
	})
	r.Delete("/me/device", func(w http.ResponseWriter, r *http.Request) {
		_, err := s.pool.Exec(r.Context(), `DELETE FROM devices WHERE session_id = $1`, auth.CurrentSession(r.Context()).ID)
		s.done(w, r, err)
	})
}

func (s *Service) done(w http.ResponseWriter, r *http.Request, err error) {
	if err != nil {
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
