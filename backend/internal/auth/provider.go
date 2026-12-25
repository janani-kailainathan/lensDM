package auth

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"fmt"
	"net/http"
	"slices"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
)

// Provider is a way to sign in.
type Provider string

const (
	Apple  Provider = "apple"
	Google Provider = "google"
)

// Endpoints are the addresses of Apple and Google. Tests replace them.
type Endpoints struct {
	AppleIssuer, AppleKeys, AppleToken, AppleRevoke string
	GoogleIssuer, GoogleKeys                        string
	AppleAuthorize, GoogleAuthorize                 string // sign-in pages for the website
}

// RealEndpoints are the production addresses.
var RealEndpoints = Endpoints{
	AppleIssuer:  "https://appleid.apple.com",
	AppleKeys:    "https://appleid.apple.com/auth/keys",
	AppleToken:   "https://appleid.apple.com/auth/token",
	AppleRevoke:  "https://appleid.apple.com/auth/revoke",
	GoogleIssuer: "https://accounts.google.com",
	GoogleKeys:   "https://www.googleapis.com/oauth2/v3/certs",

	AppleAuthorize:  "https://appleid.apple.com/auth/authorize",
	GoogleAuthorize: "https://accounts.google.com/o/oauth2/v2/auth",
}

var providerHTTP = &http.Client{Timeout: 8 * time.Second}

// errBadToken means the sign-in itself is not valid, as opposed to a fault on
// our side or the provider's.
var errBadToken = errors.New("sign-in token rejected")

// identity is who the provider says is signing in.
type identity struct {
	Subject  string // the provider's permanent user ID
	Email    string
	ClientID string // which of our apps the token was made for
}

// tokenVerifier checks one provider's identity tokens.
type tokenVerifier struct {
	oidc      *oidc.IDTokenVerifier
	clientIDs []string
}

func newTokenVerifier(issuer, keysURL string, clientIDs []string) *tokenVerifier {
	// The key set caches the provider's public keys for the life of this context.
	ctx := oidc.ClientContext(context.Background(), providerHTTP)
	return &tokenVerifier{
		oidc: oidc.NewVerifier(issuer, oidc.NewRemoteKeySet(ctx, keysURL), &oidc.Config{
			SkipClientIDCheck: true, // checked below: we accept several apps
		}),
		clientIDs: clientIDs,
	}
}

// verify checks the signature, issuer, expiry and audience. The caller must
// check the nonce unless the token came straight from the provider.
func (v *tokenVerifier) verify(ctx context.Context, raw string) (identity, string, error) {
	tok, err := v.oidc.Verify(ctx, raw)
	if err != nil {
		return identity{}, "", fmt.Errorf("%w: %w", errBadToken, err)
	}
	if len(tok.Audience) != 1 || !slices.Contains(v.clientIDs, tok.Audience[0]) {
		return identity{}, "", fmt.Errorf("%w: made for %v", errBadToken, tok.Audience)
	}
	if tok.Subject == "" {
		return identity{}, "", fmt.Errorf("%w: no subject", errBadToken)
	}
	var claims struct {
		Email string `json:"email"`
	}
	if err := tok.Claims(&claims); err != nil {
		return identity{}, "", fmt.Errorf("%w: %w", errBadToken, err)
	}
	return identity{Subject: tok.Subject, Email: claims.Email, ClientID: tok.Audience[0]}, tok.Nonce, nil
}

// nonceMatches reports whether claim is the hex SHA-256 of the app's nonce.
// The app sends the provider only the hash, so a stolen token cannot be used
// without the original nonce.
func nonceMatches(nonce, claim string) bool {
	sum := sha256.Sum256([]byte(nonce))
	return nonce != "" && subtle.ConstantTimeCompare([]byte(hex.EncodeToString(sum[:])), []byte(claim)) == 1
}
