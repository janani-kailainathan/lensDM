// Package auth signs people in with Apple or Google, keeps their sessions and
// deletes accounts. The design is in IDENTITY.md.
package auth

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/jobs"
	"lensdm/internal/secret"
)

const (
	sessionLifetime = 90 * 24 * time.Hour // since last use
	sessionRefresh  = 24 * time.Hour      // how often "last use" is written

	// JobRevokeApple withdraws our access to a deleted user's Apple account.
	JobRevokeApple = "revoke_apple_token"
	applePurpose   = "apple_refresh_token"
)

// Account statuses.
const statusActive = "active"

var (
	errUnauthenticated = errors.New("not signed in")
	errBanned          = errors.New("banned")
	errMethodInUse     = errors.New("login method belongs to another account")
	errProviderDown    = errors.New("sign-in provider unavailable")
)

// Config sets up a Service.
type Config struct {
	AppleClientIDs          []string // app bundle IDs
	GoogleClientIDs         []string
	AppleWebID, GoogleWebID string    // for the website; empty = no button
	AppleKey                *AppleKey // nil only in dev: deletion then cannot revoke Apple access
	Endpoints               Endpoints
	ClientIPHeader          string // set by our proxy; empty = use the connection's address
}

// Service handles sign-in, sessions and account deletion.
type Service struct {
	pool      *pgxpool.Pool
	logger    *slog.Logger
	box       *secret.Box
	hasher    *secret.Hasher
	verifiers map[Provider]*tokenVerifier
	apple     *appleClient
	web       map[Provider]webLogin
	ipHeader  string
	wakeJobs  func()
}

// New returns a Service.
func New(pool *pgxpool.Pool, logger *slog.Logger, box *secret.Box, hasher *secret.Hasher, cfg Config) (*Service, error) {
	s := &Service{
		pool: pool, logger: logger, box: box, hasher: hasher, ipHeader: cfg.ClientIPHeader,
		verifiers: map[Provider]*tokenVerifier{
			Apple:  newTokenVerifier(cfg.Endpoints.AppleIssuer, cfg.Endpoints.AppleKeys, cfg.AppleClientIDs),
			Google: newTokenVerifier(cfg.Endpoints.GoogleIssuer, cfg.Endpoints.GoogleKeys, cfg.GoogleClientIDs),
		},
		wakeJobs: func() {},
	}
	if cfg.AppleKey != nil {
		var err error
		if s.apple, err = newAppleClient(*cfg.AppleKey, cfg.Endpoints); err != nil {
			return nil, err
		}
	}
	s.web = map[Provider]webLogin{}
	if id := cfg.AppleWebID; id != "" {
		s.web[Apple] = webLogin{id, cfg.Endpoints.AppleAuthorize, newTokenVerifier(cfg.Endpoints.AppleIssuer, cfg.Endpoints.AppleKeys, []string{id})}
	}
	if id := cfg.GoogleWebID; id != "" {
		s.web[Google] = webLogin{id, cfg.Endpoints.GoogleAuthorize, newTokenVerifier(cfg.Endpoints.GoogleIssuer, cfg.Endpoints.GoogleKeys, []string{id})}
	}
	return s, nil
}

// Jobs returns this package's background work.
func (s *Service) Jobs() map[string]jobs.Handler {
	return map[string]jobs.Handler{JobRevokeApple: s.revokeApple}
}

// OnEnqueue sets what to call after a job was added. Call it before serving.
func (s *Service) OnEnqueue(wake func()) { s.wakeJobs = wake }

// Credentials are what the app gets from Apple or Google.
type Credentials struct {
	IDToken           string `json:"id_token"`
	Nonce             string `json:"nonce"`                        // the original; the provider was given its SHA-256 in hex
	AuthorizationCode string `json:"authorization_code,omitempty"` // Apple only
}

// login is a checked identity, ready to store.
type login struct {
	provider Provider
	identity
	sealedToken []byte // Apple refresh token, or nil
}

// appleSecret is stored encrypted. Revoking needs the app the token was made for.
type appleSecret struct {
	ClientID     string `json:"client_id"`
	RefreshToken string `json:"refresh_token"`
}

// check proves the credentials are genuine and not banned.
func (s *Service) check(ctx context.Context, p Provider, c Credentials) (login, error) {
	id, nonce, err := s.verifiers[p].verify(ctx, c.IDToken)
	if err != nil {
		return login{}, err
	}
	if !nonceMatches(c.Nonce, nonce) {
		return login{}, fmt.Errorf("%w: nonce does not match", errBadToken)
	}
	l := login{provider: p, identity: id}

	var banned bool
	if err := s.pool.QueryRow(ctx, `
SELECT EXISTS (SELECT 1 FROM banned_identifiers WHERE type = $1 AND value_hash = $2)`,
		string(p), s.hasher.Hash(string(p), id.Subject)).Scan(&banned); err != nil {
		return login{}, err
	}
	if banned {
		return login{}, errBanned
	}

	// Exchange on every sign-in: if the person removed lensDM in their Apple
	// settings and came back, the stored token no longer works.
	if p == Apple && s.apple != nil {
		tokens, err := s.apple.exchange(ctx, id.ClientID, c.AuthorizationCode)
		if errors.Is(err, errBadToken) {
			return login{}, err
		}
		if err != nil {
			return login{}, fmt.Errorf("%w: %w", errProviderDown, err)
		}
		// The code must belong to the same person as the identity token.
		owner, _, err := s.verifiers[Apple].verify(ctx, tokens.IDToken)
		if err != nil {
			return login{}, err
		}
		if owner.Subject != id.Subject {
			return login{}, fmt.Errorf("%w: code belongs to someone else", errBadToken)
		}
		raw, err := json.Marshal(appleSecret{ClientID: id.ClientID, RefreshToken: tokens.RefreshToken})
		if err != nil {
			return login{}, err
		}
		l.sealedToken = s.box.Seal(raw, applePurpose)
	}
	return l, nil
}

// SignIn returns a new session, creating the account on first use.
func (s *Service) SignIn(ctx context.Context, p Provider, c Credentials) (SignInResponse, error) {
	l, err := s.check(ctx, p, c)
	if err != nil {
		return SignInResponse{}, err
	}
	var out SignInResponse
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) (err error) {
		out, err = s.signIn(ctx, tx, l)
		return err
	})
	return out, err
}

func (s *Service) signIn(ctx context.Context, tx pgx.Tx, l login) (out SignInResponse, err error) {
	accountID, created, err := s.findOrCreateAccount(ctx, tx, l)
	if err != nil {
		return out, err
	}
	out.NewAccount = created
	if out.Token, out.ExpiresAt, err = createSession(ctx, tx, accountID); err != nil {
		return out, err
	}
	out.Account, err = loadAccount(ctx, tx, accountID)
	return out, err
}

const upsertExistingSQL = `
UPDATE login_methods SET email = COALESCE(NULLIF($3, ''), email),
                         encrypted_refresh_token = COALESCE($4, encrypted_refresh_token)
WHERE type = $1 AND value = $2 RETURNING account_id::text`

func (s *Service) findOrCreateAccount(ctx context.Context, tx pgx.Tx, l login) (accountID string, created bool, err error) {
	// Two first sign-ins at the same moment must not make two accounts.
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`, string(l.provider)+":"+l.Subject); err != nil {
		return "", false, err
	}
	err = tx.QueryRow(ctx, upsertExistingSQL, string(l.provider), l.Subject, l.Email, l.sealedToken).Scan(&accountID)
	if !errors.Is(err, pgx.ErrNoRows) {
		return accountID, false, err
	}
	if err := tx.QueryRow(ctx, `
WITH person AS (INSERT INTO people DEFAULT VALUES RETURNING id)
INSERT INTO accounts (person_id) SELECT id FROM person RETURNING id::text`).Scan(&accountID); err != nil {
		return "", false, err
	}
	return accountID, true, s.insertMethod(ctx, tx, accountID, l)
}

func (s *Service) insertMethod(ctx context.Context, tx pgx.Tx, accountID string, l login) error {
	if _, err := tx.Exec(ctx, `
INSERT INTO login_methods (account_id, type, value, email, encrypted_refresh_token)
VALUES ($1, $2, $3, NULLIF($4, ''), $5)`, accountID, string(l.provider), l.Subject, l.Email, l.sealedToken); err != nil {
		return err
	}
	// One free month per person, also after deleting an account.
	_, err := tx.Exec(ctx, `SELECT use_trial($1, $2, $3)`, accountID, string(l.provider), s.hasher.Hash(string(l.provider), l.Subject))
	return err
}

// AddLoginMethod lets a signed-in person also sign in another way.
func (s *Service) AddLoginMethod(ctx context.Context, accountID string, p Provider, c Credentials) (Account, error) {
	l, err := s.check(ctx, p, c)
	if err != nil {
		return Account{}, err
	}
	var out Account
	err = pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`, string(p)+":"+l.Subject); err != nil {
			return err
		}
		var owner string
		err := tx.QueryRow(ctx, `SELECT account_id::text FROM login_methods WHERE type = $1 AND value = $2`, string(p), l.Subject).Scan(&owner)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			err = s.insertMethod(ctx, tx, accountID, l)
		case err == nil && owner != accountID:
			err = errMethodInUse // never merge accounts automatically
		case err == nil: // already added: a repeat is fine
			err = tx.QueryRow(ctx, upsertExistingSQL, string(p), l.Subject, l.Email, l.sealedToken).Scan(&owner)
		}
		if err != nil {
			return err
		}
		out, err = loadAccount(ctx, tx, accountID)
		return err
	})
	return out, err
}

// Session is who is making a request.
type Session struct {
	ID        string
	AccountID string
	PersonID  string
	Status    string
	PlanUntil time.Time // end of the free month or paid plan
}

func hashToken(token string) []byte {
	sum := sha256.Sum256([]byte(token))
	return sum[:]
}

func createSession(ctx context.Context, tx pgx.Tx, accountID string) (token string, expires time.Time, err error) {
	raw := make([]byte, 32)
	_, _ = rand.Read(raw) // never fails: see crypto/rand
	token = base64.RawURLEncoding.EncodeToString(raw)
	expires = time.Now().Add(sessionLifetime).UTC().Truncate(time.Second)
	if _, err := tx.Exec(ctx, `DELETE FROM sessions WHERE expires_at < NOW()`); err != nil {
		return "", time.Time{}, err
	}
	_, err = tx.Exec(ctx, `INSERT INTO sessions (account_id, token_hash, expires_at) VALUES ($1, $2, $3)`,
		accountID, hashToken(token), expires)
	return token, expires, err
}

// Authenticate finds the session for a token and keeps it alive.
func (s *Service) Authenticate(ctx context.Context, token string) (Session, error) {
	var out Session
	var lastUsed time.Time
	err := s.pool.QueryRow(ctx, `
SELECT s.id::text, a.id::text, a.person_id::text, a.status, a.plan_until, s.last_used_at
FROM sessions s JOIN accounts a ON a.id = s.account_id
WHERE s.token_hash = $1 AND s.expires_at > NOW()`, hashToken(token)).
		Scan(&out.ID, &out.AccountID, &out.PersonID, &out.Status, &out.PlanUntil, &lastUsed)
	if errors.Is(err, pgx.ErrNoRows) {
		return Session{}, errUnauthenticated
	}
	if err != nil {
		return Session{}, err
	}
	if time.Since(lastUsed) > sessionRefresh {
		if _, err := s.pool.Exec(ctx, `UPDATE sessions SET last_used_at = NOW(), expires_at = $2 WHERE id = $1`,
			out.ID, time.Now().Add(sessionLifetime)); err != nil {
			return Session{}, err
		}
	}
	return out, nil
}

// SignOut ends one session.
func (s *Service) SignOut(ctx context.Context, sessionID string) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM sessions WHERE id = $1`, sessionID)
	return err
}

// Account is the signed-in person's own account.
type Account struct {
	ID           string        `json:"id"`
	Status       string        `json:"status"`
	Verified     bool          `json:"verified"`
	LoginMethods []LoginMethod `json:"login_methods"`
	CreatedAt    time.Time     `json:"created_at"`
}

// LoginMethod is one way the person can sign in.
type LoginMethod struct {
	Type      Provider  `json:"type"`
	Email     *string   `json:"email"`
	CreatedAt time.Time `json:"created_at"`
}

// SignInResponse is the result of a sign-in. Token is shown only once.
type SignInResponse struct {
	Token      string    `json:"token"`
	ExpiresAt  time.Time `json:"expires_at"`
	NewAccount bool      `json:"new_account"`
	Account    Account   `json:"account"`
}

type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func loadAccount(ctx context.Context, db querier, accountID string) (Account, error) {
	a := Account{LoginMethods: []LoginMethod{}}
	err := db.QueryRow(ctx, `
SELECT a.id::text, a.status, p.verified_at IS NOT NULL, a.created_at
FROM accounts a JOIN people p ON p.id = a.person_id WHERE a.id = $1`, accountID).
		Scan(&a.ID, &a.Status, &a.Verified, &a.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return Account{}, errUnauthenticated // deleted a moment ago
	}
	if err != nil {
		return Account{}, err
	}
	a.CreatedAt = a.CreatedAt.UTC()
	rows, err := db.Query(ctx, `SELECT type, email, created_at FROM login_methods WHERE account_id = $1 ORDER BY created_at, id`, accountID)
	if err != nil {
		return Account{}, err
	}
	var m LoginMethod
	_, err = pgx.ForEachRow(rows, []any{&m.Type, &m.Email, &m.CreatedAt}, func() error {
		m.CreatedAt = m.CreatedAt.UTC()
		a.LoginMethods = append(a.LoginMethods, m)
		return nil
	})
	return a, err
}

type revokePayload struct {
	Sealed []byte `json:"sealed"` // still encrypted while it waits
}

// DeleteAccount erases the person and everything that belongs to them. Bans
// are kept separately, so deleting does not lift one.
func (s *Service) DeleteAccount(ctx context.Context, accountID string) error {
	err := pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		var personID string
		err := tx.QueryRow(ctx, `SELECT person_id::text FROM accounts WHERE id = $1 FOR UPDATE`, accountID).Scan(&personID)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // already deleted
		}
		if err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT encrypted_refresh_token FROM login_methods WHERE account_id = $1 AND encrypted_refresh_token IS NOT NULL`, accountID)
		if err != nil {
			return err
		}
		tokens, err := pgx.CollectRows(rows, pgx.RowTo[[]byte])
		if err != nil {
			return err
		}
		for _, sealed := range tokens {
			if err := jobs.Enqueue(ctx, tx, JobRevokeApple, revokePayload{sealed}); err != nil {
				return err
			}
		}
		_, err = tx.Exec(ctx, `DELETE FROM people WHERE id = $1`, personID)
		return err
	})
	if err == nil {
		s.wakeJobs()
	}
	return err
}

func (s *Service) revokeApple(ctx context.Context, raw json.RawMessage) error {
	if s.apple == nil {
		return errors.New("apple key is not configured")
	}
	var p revokePayload
	if err := json.Unmarshal(raw, &p); err != nil {
		return err
	}
	plain, err := s.box.Open(p.Sealed, applePurpose)
	if err != nil {
		return err
	}
	var t appleSecret
	if err := json.Unmarshal(plain, &t); err != nil {
		return err
	}
	return s.apple.revoke(ctx, t.ClientID, t.RefreshToken)
}
