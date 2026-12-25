package auth

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net/url"

	"github.com/jackc/pgx/v5"
)

// Problems with signing in on the website.
var (
	ErrWebSignIn    = errors.New("the sign-in did not work")
	ErrNoWebAccount = errors.New("this login has no lensDM account")
)

// webLogin is a sign-in button on the website.
type webLogin struct {
	clientID, authorize string
	verifier            *tokenVerifier
}

// WebProviders returns the logins that are set up for the website.
func (s *Service) WebProviders() []Provider {
	var out []Provider
	for _, p := range []Provider{Apple, Google} {
		if _, ok := s.web[p]; ok {
			out = append(out, p)
		}
	}
	return out
}

// WebSignInURL returns the provider's page to send a visitor to. The provider
// then makes the browser post state and an id_token to redirect.
func (s *Service) WebSignInURL(p Provider, redirect, state, nonce string) (string, bool) {
	w, ok := s.web[p]
	if !ok {
		return "", false
	}
	sum := sha256.Sum256([]byte(nonce))
	q := url.Values{
		"client_id": {w.clientID}, "redirect_uri": {redirect}, "response_type": {"id_token"}, "response_mode": {"form_post"},
		"state": {state}, "nonce": {hex.EncodeToString(sum[:])},
	}
	if p == Apple {
		q.Set("response_type", "code id_token") // as Apple's own button does; we ignore the code
	}
	if p == Google {
		q.Set("scope", "openid")
		q.Set("prompt", "select_account")
	}
	return w.authorize + "?" + q.Encode(), true
}

// WebAccount returns the account of a visitor who signed in on the website. It
// never creates one.
func (s *Service) WebAccount(ctx context.Context, p Provider, idToken, nonce string) (accountID string, err error) {
	w, ok := s.web[p]
	if !ok {
		return "", ErrWebSignIn
	}
	id, claim, err := w.verifier.verify(ctx, idToken)
	if errors.Is(err, errBadToken) || (err == nil && !nonceMatches(nonce, claim)) {
		return "", fmt.Errorf("%w: %w", ErrWebSignIn, errors.Join(err, errBadToken))
	}
	if err != nil {
		return "", err
	}
	err = s.pool.QueryRow(ctx, `SELECT account_id::text FROM login_methods WHERE type = $1 AND value = $2`, string(p), id.Subject).Scan(&accountID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNoWebAccount
	}
	return accountID, err
}
