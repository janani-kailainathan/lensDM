// Package connections holds how two people relate: interest requests, matches,
// blocks and reports.
//
//	interest: pending -> accepted | declined | withdrawn
//	match:    active  -> ended (unmatch, block or ban)
package connections

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
)

const (
	interestsPerDay = 10
	// After a "no", the same person cannot ask again for a while.
	coolDown = 30 * 24 * time.Hour
	// Stops sending and withdrawing over and over to get noticed.
	resendAfter = 24 * time.Hour
)

var (
	errNotFound    = errors.New("not found")
	errUnverified  = errors.New("verify your identity first")
	errMatched     = errors.New("you are already matched")
	errPending     = errors.New("your request is still waiting for an answer")
	errTheyAsked   = errors.New("this person already sent you a request; accept it instead")
	errOnlyFits    = errors.New("this person only accepts requests from people who fit their preferences")
	errTooSoon     = errors.New("you cannot ask this person again yet")
	errDailyLimit  = errors.New("daily limit reached; try again tomorrow")
	errNotPending  = errors.New("this request was already answered or withdrawn")
	activeMatchSQL = `ended_at IS NULL AND profile_a_id = LEAST($1::uuid, $2::uuid) AND profile_b_id = GREATEST($1::uuid, $2::uuid)`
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

// New returns a Service.
func New(pool *pgxpool.Pool, uploads *storage.Uploads, profiles *profile.Service, hub *live.Hub, pusher *push.Service, logger *slog.Logger) *Service {
	return &Service{pool, uploads, profiles, hub, pusher, logger}
}

// Interest is a request to match.
type Interest struct {
	ID          string       `json:"id"`
	Direction   string       `json:"direction"` // received or sent
	Status      string       `json:"status"`
	Person      profile.Card `json:"person"`
	CreatedAt   time.Time    `json:"created_at"`
	RespondedAt *time.Time   `json:"responded_at"`
}

// InterestList is a page of requests, newest first.
type InterestList struct {
	Interests  []Interest `json:"interests"`
	NextCursor *string    `json:"next_cursor"`
}

// Match is two people who said yes.
type Match struct {
	ID             string       `json:"id"`
	Person         profile.Card `json:"person"`
	ConversationID string       `json:"conversation_id"`
	CreatedAt      time.Time    `json:"created_at"`
}

// MatchList is a page of matches, newest first.
type MatchList struct {
	Matches    []Match `json:"matches"`
	NextCursor *string `json:"next_cursor"`
}

// InterestEvent tells an open app about a new request.
type InterestEvent struct {
	InterestID string `json:"interest_id"`
}

// MatchEvent tells an open app that a match began (match) or ended (match_ended).
type MatchEvent struct {
	MatchID        string `json:"match_id"`
	ConversationID string `json:"conversation_id"`
}

// lockPair makes everything that happens between two people take turns.
func lockPair(ctx context.Context, tx pgx.Tx, a, b string) error {
	if a == b {
		return invalid("choose someone else")
	}
	tag, err := tx.Exec(ctx, `SELECT 1 FROM profiles WHERE id IN ($1, $2) ORDER BY id FOR UPDATE`, a, b)
	if err == nil && tag.RowsAffected() != 2 {
		err = errNotFound
	}
	return err
}

func verified(ctx context.Context, tx pgx.Tx, profileID string) (ok bool, err error) {
	err = tx.QueryRow(ctx, `SELECT pe.verified_at IS NOT NULL FROM profiles p JOIN people pe ON pe.id = p.person_id WHERE p.id = $1`, profileID).Scan(&ok)
	return ok, err
}

// Send asks someone to match. Only verified people can.
func (s *Service) Send(ctx context.Context, me, to string) (Interest, error) {
	var id string
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := lockPair(ctx, tx, me, to); err != nil {
			return err
		}
		if ok, err := verified(ctx, tx, me); err != nil {
			return err
		} else if !ok {
			return errUnverified
		}
		var visible, accepts, matched, mine, theirs, tooSoon bool
		var today int
		if err := tx.QueryRow(ctx, `
SELECT profile_visible($1, $2),
       (SELECT contact_from = 'everyone' FROM settings WHERE profile_id = $2) OR fits_preferences($2, $1),
       EXISTS (SELECT 1 FROM matches WHERE `+activeMatchSQL+`),
       EXISTS (SELECT 1 FROM interests WHERE status = 'pending' AND from_profile_id = $1 AND to_profile_id = $2),
       EXISTS (SELECT 1 FROM interests WHERE status = 'pending' AND from_profile_id = $2 AND to_profile_id = $1),
       EXISTS (SELECT 1 FROM interests WHERE from_profile_id = $1 AND to_profile_id = $2 AND (
               (status = 'declined' AND responded_at > NOW() - $3::interval) OR (status = 'withdrawn' AND responded_at > NOW() - $4::interval)))
       OR EXISTS (SELECT 1 FROM matches WHERE ended_by_profile_id = $2 AND ended_at > NOW() - $3::interval
               AND profile_a_id = LEAST($1::uuid, $2::uuid) AND profile_b_id = GREATEST($1::uuid, $2::uuid)),
       (SELECT count(*) FROM interests WHERE from_profile_id = $1 AND created_at > NOW() - INTERVAL '1 day')`,
			me, to, coolDown, resendAfter).Scan(&visible, &accepts, &matched, &mine, &theirs, &tooSoon, &today); err != nil {
			return err
		}
		switch {
		case !visible:
			return errNotFound
		case matched:
			return errMatched
		case mine:
			return errPending
		case theirs:
			return errTheyAsked
		case !accepts: // after the ones above: whoever asked me may be answered
			return errOnlyFits
		case tooSoon:
			return errTooSoon
		case today >= interestsPerDay:
			return errDailyLimit
		}
		if err := tx.QueryRow(ctx, `INSERT INTO interests (from_profile_id, to_profile_id) VALUES ($1, $2) RETURNING id::text`, me, to).Scan(&id); err != nil {
			return err
		}
		return s.push.Enqueue(ctx, tx, push.Interest, id)
	})
	if err != nil {
		return Interest{}, err
	}
	s.push.Wake()
	s.hub.Send("interest", InterestEvent{id}, to)
	return s.interest(ctx, me, id)
}

// open locks both people and a pending request. received says which side me
// must be on.
func open(ctx context.Context, tx pgx.Tx, me, id string, received bool) (other string, err error) {
	sql := `SELECT to_profile_id::text FROM interests WHERE id = $1 AND from_profile_id = $2`
	if received {
		sql = `SELECT from_profile_id::text FROM interests WHERE id = $1 AND to_profile_id = $2`
	}
	err = tx.QueryRow(ctx, sql, id, me).Scan(&other)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", errNotFound
	}
	if err != nil {
		return "", err
	}
	if err := lockPair(ctx, tx, me, other); err != nil {
		return "", err
	}
	var status string
	if err := tx.QueryRow(ctx, `SELECT status FROM interests WHERE id = $1`, id).Scan(&status); err != nil {
		return "", err
	}
	if status != "pending" {
		return "", errNotPending
	}
	return other, nil
}

func answer(ctx context.Context, tx pgx.Tx, id, status string) error {
	_, err := tx.Exec(ctx, `UPDATE interests SET status = $2, responded_at = NOW() WHERE id = $1`, id, status)
	return err
}

// Accept turns a received request into a match and opens the conversation.
func (s *Service) Accept(ctx context.Context, me, id string) (Match, error) {
	var matchID, other string
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) (err error) {
		other, err = open(ctx, tx, me, id, true)
		if err != nil {
			return err
		}
		if ok, err := verified(ctx, tx, me); err != nil {
			return err
		} else if !ok {
			return errUnverified
		}
		// The sender may have been suspended or lost their verification since.
		var visible bool
		if err := tx.QueryRow(ctx, `SELECT profile_visible($1, $2)`, me, other).Scan(&visible); err != nil {
			return err
		}
		if ok, err := verified(ctx, tx, other); err != nil {
			return err
		} else if !ok || !visible {
			return errNotFound
		}
		if err := answer(ctx, tx, id, "accepted"); err != nil {
			return err
		}
		if err := tx.QueryRow(ctx, `
WITH m AS (INSERT INTO matches (profile_a_id, profile_b_id, interest_id)
    VALUES (LEAST($1::uuid, $2::uuid), GREATEST($1::uuid, $2::uuid), $3) RETURNING id),
c AS (INSERT INTO conversations (match_id) SELECT id FROM m)
SELECT id::text FROM m`, me, other, id).Scan(&matchID); err != nil {
			return err
		}
		return s.push.Enqueue(ctx, tx, push.Match, matchID)
	})
	if err != nil {
		return Match{}, err
	}
	s.push.Wake()
	list, err := s.matches(ctx, me, ` AND m.id = $2`, matchID)
	if err != nil || len(list) == 0 {
		return Match{}, errors.Join(err, errNotFound)
	}
	s.hub.Send("match", MatchEvent{matchID, list[0].ConversationID}, me, other)
	return list[0], nil
}

// Decline refuses a received request.
func (s *Service) Decline(ctx context.Context, me, id string) (Interest, error) {
	return s.close(ctx, me, id, true, "declined")
}

// Withdraw takes back a sent request.
func (s *Service) Withdraw(ctx context.Context, me, id string) (Interest, error) {
	return s.close(ctx, me, id, false, "withdrawn")
}

func (s *Service) close(ctx context.Context, me, id string, received bool, status string) (Interest, error) {
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := open(ctx, tx, me, id, received); err != nil {
			return err
		}
		return answer(ctx, tx, id, status)
	})
	if err != nil {
		return Interest{}, err
	}
	return s.interest(ctx, me, id)
}

func (s *Service) interest(ctx context.Context, me, id string) (Interest, error) {
	list, err := s.interests(ctx, me, ` AND i.id = $2`, id)
	if err != nil {
		return Interest{}, err
	}
	if len(list) == 0 {
		return Interest{}, errNotFound
	}
	return list[0], nil
}

func (s *Service) interests(ctx context.Context, me, where string, args ...any) ([]Interest, error) {
	rows, err := s.pool.Query(ctx, `
SELECT i.id::text, CASE WHEN i.to_profile_id = $1 THEN 'received' ELSE 'sent' END, i.status, i.created_at, i.responded_at,
       CASE WHEN i.to_profile_id = $1 THEN i.from_profile_id ELSE i.to_profile_id END::text
FROM interests i WHERE $1 IN (i.from_profile_id, i.to_profile_id)`+where, append([]any{me}, args...)...)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Interest, error) {
		var i Interest
		err := row.Scan(&i.ID, &i.Direction, &i.Status, &i.CreatedAt, &i.RespondedAt, &i.Person.ID)
		i.CreatedAt = i.CreatedAt.UTC()
		if i.RespondedAt != nil {
			*i.RespondedAt = i.RespondedAt.UTC()
		}
		return i, err
	})
	if err != nil {
		return nil, err
	}
	ids := make([]string, len(out))
	for i := range out {
		ids[i] = out[i].Person.ID
	}
	cards, err := s.profiles.Cards(ctx, me, ids)
	for i := range out {
		out[i].Person = cards[out[i].Person.ID]
	}
	return out, err
}

// Interests lists received or sent requests, without withdrawn ones and people
// me can no longer see.
func (s *Service) Interests(ctx context.Context, me, direction string, after httpx.Cursor, limit int) (InterestList, error) {
	var mine, other string
	switch direction {
	case "received":
		mine, other = "to_profile_id", "from_profile_id"
	case "sent":
		mine, other = "from_profile_id", "to_profile_id"
	default:
		return InterestList{}, invalid("direction must be received or sent")
	}
	list, err := s.interests(ctx, me, ` AND i.`+mine+` = $1 AND i.status <> 'withdrawn' AND profile_visible($1, i.`+other+`)
AND (i.created_at, i.id) < ($2, $3) ORDER BY i.created_at DESC, i.id DESC LIMIT $4`, after.Time, after.ID, limit+1)
	if err != nil {
		return InterestList{}, err
	}
	list, next := httpx.CutPage(list, limit, func(i Interest) httpx.Cursor { return httpx.Cursor{Time: i.CreatedAt, ID: i.ID} })
	return InterestList{list, next}, nil
}

func (s *Service) matches(ctx context.Context, me, where string, args ...any) ([]Match, error) {
	rows, err := s.pool.Query(ctx, `
SELECT m.id::text, c.id::text, m.created_at, o.id::text
FROM matches m JOIN conversations c ON c.match_id = m.id
CROSS JOIN LATERAL (SELECT CASE WHEN m.profile_a_id = $1 THEN m.profile_b_id ELSE m.profile_a_id END AS id) o
WHERE m.ended_at IS NULL AND $1 IN (m.profile_a_id, m.profile_b_id) AND profile_visible($1, o.id)`+where, append([]any{me}, args...)...)
	if err != nil {
		return nil, err
	}
	out, err := pgx.CollectRows(rows, func(row pgx.CollectableRow) (Match, error) {
		var m Match
		err := row.Scan(&m.ID, &m.ConversationID, &m.CreatedAt, &m.Person.ID)
		m.CreatedAt = m.CreatedAt.UTC()
		return m, err
	})
	if err != nil {
		return nil, err
	}
	ids := make([]string, len(out))
	for i := range out {
		ids[i] = out[i].Person.ID
	}
	cards, err := s.profiles.Cards(ctx, me, ids)
	for i := range out {
		out[i].Person = cards[out[i].Person.ID]
	}
	return out, err
}

// Matches lists active matches.
func (s *Service) Matches(ctx context.Context, me string, after httpx.Cursor, limit int) (MatchList, error) {
	list, err := s.matches(ctx, me, ` AND (m.created_at, m.id) < ($2, $3) ORDER BY m.created_at DESC, m.id DESC LIMIT $4`, after.Time, after.ID, limit+1)
	if err != nil {
		return MatchList{}, err
	}
	list, next := httpx.CutPage(list, limit, func(m Match) httpx.Cursor { return httpx.Cursor{Time: m.CreatedAt, ID: m.ID} })
	return MatchList{list, next}, nil
}

// Unmatch ends a match for both people.
func (s *Service) Unmatch(ctx context.Context, me, id string) error {
	e := MatchEvent{MatchID: id}
	var a, b string
	err := s.pool.QueryRow(ctx, `UPDATE matches m SET ended_at = NOW(), end_reason = 'unmatch', ended_by_profile_id = $2
FROM conversations c WHERE c.match_id = m.id AND m.id = $1 AND m.ended_at IS NULL AND $2 IN (m.profile_a_id, m.profile_b_id)
RETURNING m.profile_a_id::text, m.profile_b_id::text, c.id::text`, id, me).Scan(&a, &b, &e.ConversationID)
	if errors.Is(err, pgx.ErrNoRows) {
		return errNotFound
	}
	if err == nil {
		s.hub.Send("match_ended", e, a, b)
	}
	return err
}

// Blocked is someone me has blocked.
type Blocked struct {
	ID        string    `json:"id"`
	Handle    string    `json:"handle"`
	FirstName string    `json:"first_name"`
	BlockedAt time.Time `json:"blocked_at"`
}

// BlockList is everyone me has blocked.
type BlockList struct {
	Blocked []Blocked `json:"blocked"`
}

// Block hides two people from each other and ends everything between them. The
// other person is not told.
func (s *Service) Block(ctx context.Context, me, other string) error {
	var ended MatchEvent
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if err := lockPair(ctx, tx, me, other); err != nil {
			return err
		}
		err := tx.QueryRow(ctx, `SELECT m.id::text, c.id::text FROM matches m JOIN conversations c ON c.match_id = m.id WHERE `+activeMatchSQL, me, other).
			Scan(&ended.MatchID, &ended.ConversationID)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		for _, sql := range []string{
			`INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2) ON CONFLICT DO NOTHING`,
			`UPDATE matches SET ended_at = NOW(), end_reason = 'block', ended_by_profile_id = $1 WHERE ` + activeMatchSQL,
			`UPDATE interests SET status = CASE WHEN from_profile_id = $1 THEN 'withdrawn' ELSE 'declined' END, responded_at = NOW()
WHERE status = 'pending' AND (from_profile_id, to_profile_id) IN (($1, $2), ($2, $1))`,
			`DELETE FROM follows WHERE (follower_profile_id, followed_profile_id) IN (($1, $2), ($2, $1))`,
		} {
			if _, err := tx.Exec(ctx, sql, me, other); err != nil {
				return err
			}
		}
		return nil
	})
	if err == nil && ended.MatchID != "" {
		s.hub.Send("match_ended", ended, me, other) // looks the same as an unmatch
	}
	return err
}

// Unblock lets two people see each other again. A match does not come back.
func (s *Service) Unblock(ctx context.Context, me, other string) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM blocks WHERE blocker_profile_id = $1 AND blocked_profile_id = $2`, me, other)
	return err
}

// Blocks lists everyone me has blocked, newest first.
func (s *Service) Blocks(ctx context.Context, me string) (BlockList, error) {
	rows, err := s.pool.Query(ctx, `
SELECT p.id::text, p.handle, p.first_name, b.created_at FROM blocks b JOIN profiles p ON p.id = b.blocked_profile_id
WHERE b.blocker_profile_id = $1 ORDER BY b.created_at DESC LIMIT 1000`, me)
	if err != nil {
		return BlockList{}, err
	}
	list, err := pgx.CollectRows(rows, pgx.RowToStructByPos[Blocked])
	for i := range list {
		list[i].BlockedAt = list[i].BlockedAt.UTC()
	}
	return BlockList{list}, err
}
