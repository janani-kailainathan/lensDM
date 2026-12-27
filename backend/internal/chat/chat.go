// Package chat lets two matched people talk. A message is saved first, then
// sent to open apps and as a notification.
package chat

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
)

const (
	maxBody           = 4000
	messagesPerMinute = 60
)

var (
	errNotFound    = errors.New("not found")
	errUnverified  = errors.New("verify your identity first")
	errUnavailable = errors.New("this person cannot chat until they are verified again")
	errTooFast     = errors.New("too many messages; wait a minute")
)

type invalidError string

func (e invalidError) Error() string { return string(e) }

func invalid(format string, args ...any) error { return invalidError(fmt.Sprintf(format, args...)) }

// Service implements the package.
type Service struct {
	pool     *pgxpool.Pool
	uploads  *storage.Uploads
	profiles *profile.Service
	hub      *live.Hub
	push     *push.Service
	logger   *slog.Logger
}

// New returns a Service and makes it handle typing.
func New(pool *pgxpool.Pool, uploads *storage.Uploads, profiles *profile.Service, hub *live.Hub, pusher *push.Service, logger *slog.Logger) *Service {
	s := &Service{pool, uploads, profiles, hub, pusher, logger}
	hub.OnTyping(s.typing)
	return s
}

// Message is one message.
type Message struct {
	ID             string    `json:"id"`
	ConversationID string    `json:"conversation_id"`
	ClientID       string    `json:"client_id"` // chosen by the sender's app
	SenderID       string    `json:"sender_id"`
	Type           string    `json:"type"` // text or photo
	Body           string    `json:"body"`
	PhotoURL       *string   `json:"photo_url"` // works for a few minutes
	Liked          bool      `json:"liked"`     // by the person who received it
	CreatedAt      time.Time `json:"created_at"`
}

// MessageList is a page of messages, newest first.
type MessageList struct {
	Messages   []Message `json:"messages"`
	NextCursor *string   `json:"next_cursor"`
}

// Conversation is a chat with one person.
type Conversation struct {
	ID          string       `json:"id"`
	MatchID     string       `json:"match_id"`
	Person      profile.Card `json:"person"`
	LastMessage *Message     `json:"last_message"`
	Unread      int          `json:"unread_count"` // at most 100
	TheirReadAt *time.Time   `json:"their_read_at"`
	ActiveAt    *time.Time   `json:"active_at"` // when they last had the app open; now if it is; null if either of us hides it
	UpdatedAt   time.Time    `json:"updated_at"`
}

// ConversationList is a page of conversations, latest activity first.
type ConversationList struct {
	Conversations []Conversation `json:"conversations"`
	NextCursor    *string        `json:"next_cursor"`
}

// SendInput is the body of a new message: text, or a photo with an optional
// caption.
type SendInput struct {
	ClientID string `json:"client_id"`
	Body     string `json:"body"`
	UploadID string `json:"upload_id"`
}

type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

const otherSQL = `CASE WHEN m.profile_a_id = $1 THEN m.profile_b_id ELSE m.profile_a_id END`

// other returns who me talks to in a conversation that is still open.
func other(ctx context.Context, db querier, me, conversationID string) (id string, err error) {
	err = db.QueryRow(ctx, `
SELECT `+otherSQL+`::text FROM conversations c JOIN matches m ON m.id = c.match_id
WHERE c.id = $2 AND m.ended_at IS NULL AND $1 IN (m.profile_a_id, m.profile_b_id) AND profile_visible($1, `+otherSQL+`)`,
		me, conversationID).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		err = errNotFound
	}
	return id, err
}

func (s *Service) messages(ctx context.Context, db querier, where string, args ...any) ([]Message, error) {
	rows, err := db.Query(ctx, `
SELECT g.id::text, g.conversation_id::text, g.client_id::text, g.sender_profile_id::text, g.type, g.body, g.object_key, g.liked_at IS NOT NULL, g.created_at
FROM messages g WHERE `+where, args...)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(row pgx.CollectableRow) (Message, error) {
		var m Message
		err := row.Scan(&m.ID, &m.ConversationID, &m.ClientID, &m.SenderID, &m.Type, &m.Body, &m.PhotoURL, &m.Liked, &m.CreatedAt)
		m.CreatedAt = m.CreatedAt.UTC()
		if err == nil && m.PhotoURL != nil {
			*m.PhotoURL, err = s.uploads.PrivateURL(ctx, storage.Chat, *m.PhotoURL)
		}
		return m, err
	})
}

func (s *Service) sent(ctx context.Context, db querier, me, conversationID, clientID string) (*Message, error) {
	list, err := s.messages(ctx, db, `g.conversation_id = $1 AND g.sender_profile_id = $2 AND g.client_id = $3`, conversationID, me, clientID)
	if err != nil || len(list) == 0 {
		return nil, err
	}
	return &list[0], nil
}

// Send saves a message and delivers it. Sending the same client ID again
// returns the first message, so an app can safely retry.
func (s *Service) Send(ctx context.Context, accountID, me, conversationID string, in SendInput) (Message, error) {
	in.Body = strings.TrimSpace(in.Body)
	switch {
	case in.Body == "" && in.UploadID == "":
		return Message{}, invalid("write something or add a photo")
	case utf8.RuneCountInString(in.Body) > maxBody || strings.ContainsRune(in.Body, 0):
		return Message{}, invalid("body must be at most %d characters", maxBody)
	}
	them, err := other(ctx, s.pool, me, conversationID)
	if err != nil {
		return Message{}, err
	}
	if in.UploadID != "" {
		// A retry: the photo is already used, by this very message.
		if old, err := s.sent(ctx, s.pool, me, conversationID, in.ClientID); err != nil || old != nil {
			if err != nil {
				return Message{}, err
			}
			return *old, nil
		}
		if err := s.uploads.Check(ctx, accountID, in.UploadID, storage.ChatPhoto); err != nil {
			return Message{}, err
		}
	}
	var out Message
	isNew := false
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		// Profiles before the conversation, like blocking and account deletion do.
		if _, err := tx.Exec(ctx, `SELECT 1 FROM profiles WHERE id IN ($1, $2) ORDER BY id FOR KEY SHARE`, me, them); err != nil {
			return err
		}
		// One message at a time, so that they are saved in the order of their times.
		if _, err := tx.Exec(ctx, `SELECT 1 FROM conversations WHERE id = $1 FOR UPDATE`, conversationID); err != nil {
			return err
		}
		if _, err := other(ctx, tx, me, conversationID); err != nil { // may have ended while we waited
			return err
		}
		old, err := s.sent(ctx, tx, me, conversationID, in.ClientID)
		if err != nil {
			return err
		}
		if old != nil {
			out = *old
			return nil
		}
		var mine, theirs bool
		var recent int
		if err := tx.QueryRow(ctx, `
SELECT (SELECT pe.verified_at IS NOT NULL FROM profiles p JOIN people pe ON pe.id = p.person_id WHERE p.id = $1),
       (SELECT pe.verified_at IS NOT NULL FROM profiles p JOIN people pe ON pe.id = p.person_id WHERE p.id = $2),
       (SELECT count(*) FROM messages WHERE sender_profile_id = $1 AND created_at > NOW() - INTERVAL '1 minute')`, me, them).
			Scan(&mine, &theirs, &recent); err != nil {
			return err
		}
		switch {
		case !mine:
			return errUnverified
		case !theirs:
			return errUnavailable
		case recent >= messagesPerMinute:
			return errTooFast
		}
		kind := "text"
		var key *string
		if in.UploadID != "" {
			k, err := s.uploads.Attach(ctx, tx, accountID, in.UploadID)
			if err != nil {
				return err
			}
			kind, key = "photo", &k
		}
		if _, err := tx.Exec(ctx, `
INSERT INTO messages (conversation_id, sender_profile_id, client_id, type, body, object_key, created_at)
VALUES ($1, $2, $3, $4, $5, $6, GREATEST(clock_timestamp(),
    (SELECT max(created_at) + INTERVAL '1 microsecond' FROM messages WHERE conversation_id = $1)))`,
			conversationID, me, in.ClientID, kind, in.Body, key); err != nil {
			return err
		}
		if old, err = s.sent(ctx, tx, me, conversationID, in.ClientID); err != nil {
			return err
		}
		out, isNew = *old, true
		return s.push.Enqueue(ctx, tx, push.Message, out.ID)
	})
	if err != nil {
		return Message{}, err
	}
	if isNew {
		s.hub.Send("message", out, me, them) // me: my other devices
		s.push.Wake()
	}
	return out, nil
}

// Messages lists a conversation, newest first.
func (s *Service) Messages(ctx context.Context, me, conversationID string, after httpx.Cursor, limit int) (MessageList, error) {
	if _, err := other(ctx, s.pool, me, conversationID); err != nil {
		return MessageList{}, err
	}
	list, err := s.messages(ctx, s.pool, `g.conversation_id = $1 AND (g.created_at, g.id) < ($2, $3) ORDER BY g.created_at DESC, g.id DESC LIMIT $4`,
		conversationID, after.Time, after.ID, limit+1)
	if err != nil {
		return MessageList{}, err
	}
	list, next := httpx.CutPage(list, limit, func(m Message) httpx.Cursor { return httpx.Cursor{Time: m.CreatedAt, ID: m.ID} })
	return MessageList{list, next}, nil
}

// Message returns one message, for example to renew the link of its photo.
func (s *Service) Message(ctx context.Context, me, id string) (Message, error) {
	list, err := s.messages(ctx, s.pool, `g.id = $1`, id)
	if err != nil {
		return Message{}, err
	}
	if len(list) == 0 {
		return Message{}, errNotFound
	}
	_, err = other(ctx, s.pool, me, list[0].ConversationID)
	if err != nil {
		return Message{}, err
	}
	return list[0], nil
}

// Like adds or removes a heart on a message from the other person.
func (s *Service) Like(ctx context.Context, me, id string, liked bool) error {
	m, err := s.Message(ctx, me, id)
	if err != nil {
		return err
	}
	if m.SenderID == me {
		return invalid("you can only like messages you received")
	}
	tag, err := s.pool.Exec(ctx, `UPDATE messages SET liked_at = CASE WHEN $2 THEN NOW() END WHERE id = $1 AND (liked_at IS NOT NULL) <> $2`, id, liked)
	if err == nil && tag.RowsAffected() > 0 {
		s.hub.Send("like", LikeEvent{m.ConversationID, id, liked}, me, m.SenderID)
	}
	return err
}

// LikeEvent says that a heart was added or removed.
type LikeEvent struct {
	ConversationID string `json:"conversation_id"`
	MessageID      string `json:"message_id"`
	Liked          bool   `json:"liked"`
}

// ReadEvent says how far someone has read.
type ReadEvent struct {
	ConversationID string    `json:"conversation_id"`
	ProfileID      string    `json:"profile_id"`
	ReadAt         time.Time `json:"read_at"`
}

// TypingEvent says that someone is typing.
type TypingEvent struct {
	ConversationID string `json:"conversation_id"`
	ProfileID      string `json:"profile_id"`
}

// Read marks everything up to and including a message as read.
func (s *Service) Read(ctx context.Context, me, conversationID, messageID string) error {
	them, err := other(ctx, s.pool, me, conversationID)
	if err != nil {
		return err
	}
	var at time.Time
	err = s.pool.QueryRow(ctx, `SELECT created_at FROM messages WHERE id = $1 AND conversation_id = $2`, messageID, conversationID).Scan(&at)
	if errors.Is(err, pgx.ErrNoRows) {
		return errNotFound
	}
	if err != nil {
		return err
	}
	tag, err := s.pool.Exec(ctx, `
INSERT INTO read_markers AS r (conversation_id, profile_id, read_at) VALUES ($1, $2, $3)
ON CONFLICT (conversation_id, profile_id) DO UPDATE SET read_at = $3 WHERE r.read_at < $3`, conversationID, me, at)
	if err == nil && tag.RowsAffected() > 0 {
		s.hub.Send("read", ReadEvent{conversationID, me, at.UTC()}, me, them)
	}
	return err
}

func (s *Service) typing(ctx context.Context, me, conversationID string) {
	them, err := other(ctx, s.pool, me, conversationID)
	if err == nil {
		s.hub.Send("typing", TypingEvent{conversationID, me}, them)
	} else if !errors.Is(err, errNotFound) {
		s.logger.Error("typing", "error", err)
	}
}

func (s *Service) conversations(ctx context.Context, me, where string, args ...any) ([]Conversation, error) {
	rows, err := s.pool.Query(ctx, `
SELECT * FROM (
    SELECT c.id::text AS id, m.id::text AS match_id, `+otherSQL+`::text AS person, l.id::text AS last, unread_messages(c.id, $1) AS unread,
           (SELECT r.read_at FROM read_markers r WHERE r.conversation_id = c.id AND r.profile_id = `+otherSQL+`) AS their_read_at,
           (SELECT p.last_active_at FROM profiles p JOIN settings t ON t.profile_id = p.id AND t.show_activity
            JOIN settings i ON i.profile_id = $1 AND i.show_activity WHERE p.id = `+otherSQL+`) AS active_at,
           COALESCE(l.created_at, m.created_at) AS at
    FROM matches m JOIN conversations c ON c.match_id = m.id
    LEFT JOIN LATERAL (SELECT g.id, g.created_at FROM messages g WHERE g.conversation_id = c.id
        ORDER BY g.created_at DESC, g.id DESC LIMIT 1) l ON TRUE
    WHERE m.ended_at IS NULL AND $1 IN (m.profile_a_id, m.profile_b_id) AND profile_visible($1, `+otherSQL+`)
) x WHERE `+where, append([]any{me}, args...)...)
	if err != nil {
		return nil, err
	}
	var people, last []string
	out, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Conversation, error) {
		var c Conversation
		var lastID *string
		err := row.Scan(&c.ID, &c.MatchID, &c.Person.ID, &lastID, &c.Unread, &c.TheirReadAt, &c.ActiveAt, &c.UpdatedAt)
		c.UpdatedAt = c.UpdatedAt.UTC()
		if c.TheirReadAt != nil {
			*c.TheirReadAt = c.TheirReadAt.UTC()
		}
		if c.ActiveAt != nil {
			if s.hub.Online(c.Person.ID) {
				*c.ActiveAt = time.Now()
			}
			*c.ActiveAt = c.ActiveAt.UTC()
		}
		people = append(people, c.Person.ID)
		if lastID != nil {
			last = append(last, *lastID)
		}
		return c, err
	})
	if err != nil || len(out) == 0 {
		return nil, err
	}
	cards, err := s.profiles.Cards(ctx, me, people)
	if err != nil {
		return nil, err
	}
	list, err := s.messages(ctx, s.pool, `g.id = ANY ($1::uuid[])`, last)
	if err != nil {
		return nil, err
	}
	byConversation := map[string]*Message{}
	for i := range list {
		byConversation[list[i].ConversationID] = &list[i]
	}
	for i := range out {
		out[i].Person = cards[out[i].Person.ID]
		out[i].LastMessage = byConversation[out[i].ID]
	}
	return out, nil
}

// Conversations lists my chats, including matches without a message yet.
func (s *Service) Conversations(ctx context.Context, me string, after httpx.Cursor, limit int) (ConversationList, error) {
	list, err := s.conversations(ctx, me, `(at, id::uuid) < ($2, $3::uuid) ORDER BY at DESC, id::uuid DESC LIMIT $4`, after.Time, after.ID, limit+1)
	if err != nil {
		return ConversationList{}, err
	}
	list, next := httpx.CutPage(list, limit, func(c Conversation) httpx.Cursor { return httpx.Cursor{Time: c.UpdatedAt, ID: c.ID} })
	return ConversationList{list, next}, nil
}

// Conversation returns one chat.
func (s *Service) Conversation(ctx context.Context, me, id string) (Conversation, error) {
	list, err := s.conversations(ctx, me, `id = $2`, id)
	if err != nil {
		return Conversation{}, err
	}
	if len(list) == 0 {
		return Conversation{}, errNotFound
	}
	return list[0], nil
}
