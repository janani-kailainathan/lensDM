package chat

import (
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// HistoryPageSize is the fixed page size for chat history.
const HistoryPageSize = 20

// Cursor marks a position in a room's history: messages strictly older than
// (CreatedAt, ID) come next. ID breaks ties between equal timestamps.
type Cursor struct {
	CreatedAt time.Time
	ID        string
}

// Encode renders the cursor as an opaque URL-safe token.
func (c Cursor) Encode() string {
	raw := c.CreatedAt.UTC().Format(time.RFC3339Nano) + "|" + c.ID
	return base64.RawURLEncoding.EncodeToString([]byte(raw))
}

// ParseCursor decodes a token produced by Cursor.Encode.
func ParseCursor(token string) (Cursor, error) {
	raw, err := base64.RawURLEncoding.DecodeString(token)
	if err != nil {
		return Cursor{}, errors.New("malformed cursor")
	}
	ts, id, ok := strings.Cut(string(raw), "|")
	if !ok {
		return Cursor{}, errors.New("malformed cursor")
	}
	t, err := time.Parse(time.RFC3339Nano, ts)
	if err != nil {
		return Cursor{}, errors.New("malformed cursor timestamp")
	}
	u, err := uuid.Parse(id)
	if err != nil {
		return Cursor{}, errors.New("malformed cursor id")
	}
	return Cursor{CreatedAt: t, ID: u.String()}, nil
}

// PGStore is the Postgres implementation of chat persistence.
type PGStore struct {
	pool *pgxpool.Pool
}

// NewPGStore creates a store.
func NewPGStore(pool *pgxpool.Pool) *PGStore { return &PGStore{pool: pool} }

const upsertRoomsSQL = `
INSERT INTO chat_rooms (id, user_a, user_b)
SELECT r.id, r.user_a, r.user_b
FROM unnest($1::text[]::uuid[], $2::text[]::uuid[], $3::text[]::uuid[]) AS r (id, user_a, user_b)
WHERE EXISTS (SELECT 1 FROM users u WHERE u.id = r.user_a)
  AND EXISTS (SELECT 1 FROM users u WHERE u.id = r.user_b)
ON CONFLICT DO NOTHING`

// Messages whose room could not be created (unknown user) are filtered out
// instead of failing the batch; re-delivered ids are ignored.
const insertMessagesSQL = `
INSERT INTO chat_messages (id, room_id, sender_id, msg_type, body, media_key, created_at)
SELECT m.id, m.room_id, m.sender_id, m.msg_type, m.body, NULLIF(m.media_key, ''), m.created_at
FROM unnest($1::text[]::uuid[], $2::text[]::uuid[], $3::text[]::uuid[],
            $4::text[], $5::text[], $6::text[], $7::timestamptz[])
     AS m (id, room_id, sender_id, msg_type, body, media_key, created_at)
WHERE EXISTS (SELECT 1 FROM chat_rooms r WHERE r.id = m.room_id)
ON CONFLICT (id) DO NOTHING`

// InsertBatch bulk-inserts messages in one transaction using array
// parameters (two statements regardless of batch size).
func (s *PGStore) InsertBatch(ctx context.Context, msgs []MessagePacket) (int64, error) {
	if len(msgs) == 0 {
		return 0, nil
	}

	n := len(msgs)
	ids := make([]string, n)
	roomIDs := make([]string, n)
	senders := make([]string, n)
	types := make([]string, n)
	bodies := make([]string, n)
	mediaKeys := make([]string, n)
	createdAt := make([]time.Time, n)

	seenRoom := make(map[string]struct{}, n)
	var rIDs, rA, rB []string
	for i, m := range msgs {
		ids[i], roomIDs[i], senders[i] = m.ID, m.RoomID, m.SenderID
		types[i], bodies[i], mediaKeys[i], createdAt[i] = m.Type, m.Body, m.MediaKey, m.CreatedAt
		if _, ok := seenRoom[m.RoomID]; ok {
			continue
		}
		seenRoom[m.RoomID] = struct{}{}
		a, b := m.SenderID, m.RecipientID
		if a > b {
			a, b = b, a
		}
		rIDs, rA, rB = append(rIDs, m.RoomID), append(rA, a), append(rB, b)
	}

	var inserted int64
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, upsertRoomsSQL, rIDs, rA, rB); err != nil {
			return fmt.Errorf("upsert chat rooms: %w", err)
		}
		tag, err := tx.Exec(ctx, insertMessagesSQL, ids, roomIDs, senders, types, bodies, mediaKeys, createdAt)
		if err != nil {
			return fmt.Errorf("insert chat messages: %w", err)
		}
		inserted = tag.RowsAffected()
		return nil
	})
	if err != nil {
		return 0, err
	}
	return inserted, nil
}

// History returns up to HistoryPageSize messages of a room, newest first,
// strictly older than before (or the newest messages if before is nil).
func (s *PGStore) History(ctx context.Context, roomID string, before *Cursor) ([]MessagePacket, error) {
	var (
		rows pgx.Rows
		err  error
	)
	const cols = `SELECT id::text, room_id::text, sender_id::text, msg_type, body,
	                     COALESCE(media_key, ''), created_at
	              FROM chat_messages`
	if before == nil {
		rows, err = s.pool.Query(ctx, cols+`
			WHERE room_id = $1::text::uuid
			ORDER BY created_at DESC, id DESC
			LIMIT $2`, roomID, HistoryPageSize)
	} else {
		rows, err = s.pool.Query(ctx, cols+`
			WHERE room_id = $1::text::uuid
			  AND (created_at, id) < ($2::timestamptz, $3::text::uuid)
			ORDER BY created_at DESC, id DESC
			LIMIT $4`, roomID, before.CreatedAt, before.ID, HistoryPageSize)
	}
	if err != nil {
		return nil, fmt.Errorf("query chat history: %w", err)
	}
	defer rows.Close()

	out := make([]MessagePacket, 0, HistoryPageSize)
	for rows.Next() {
		var m MessagePacket
		if err := rows.Scan(&m.ID, &m.RoomID, &m.SenderID, &m.Type, &m.Body, &m.MediaKey, &m.CreatedAt); err != nil {
			return nil, fmt.Errorf("scan chat message: %w", err)
		}
		out = append(out, m)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("iterate chat history: %w", err)
	}
	return out, nil
}

// UserExists reports whether a user id is registered.
func (s *PGStore) UserExists(ctx context.Context, userID string) (bool, error) {
	var ok bool
	err := s.pool.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM users WHERE id = $1::text::uuid)`, userID).Scan(&ok)
	if err != nil {
		return false, fmt.Errorf("check user: %w", err)
	}
	return ok, nil
}
