package auth

import (
	"context"
	"crypto/ecdsa"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"
)

// AppleKey signs our requests to Apple. It comes from the Apple Developer site.
type AppleKey struct {
	TeamID string
	KeyID  string
	PEM    []byte // contents of the .p8 file
}

// appleClient trades sign-in codes for refresh tokens and revokes them. Apple
// requires the revocation when someone deletes their account.
type appleClient struct {
	teamID string
	signer jose.Signer
	ep     Endpoints
}

func newAppleClient(key AppleKey, ep Endpoints) (*appleClient, error) {
	block, _ := pem.Decode(key.PEM)
	if block == nil {
		return nil, errors.New("apple private key is not PEM")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("apple private key: %w", err)
	}
	ec, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("apple private key is not an EC key")
	}
	signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.ES256, Key: ec},
		(&jose.SignerOptions{}).WithHeader("kid", key.KeyID))
	if err != nil {
		return nil, fmt.Errorf("apple private key: %w", err)
	}
	return &appleClient{teamID: key.TeamID, signer: signer, ep: ep}, nil
}

func (c *appleClient) clientSecret(clientID string) (string, error) {
	now := time.Now()
	return jwt.Signed(c.signer).Claims(jwt.Claims{
		Issuer:   c.teamID,
		Subject:  clientID,
		Audience: jwt.Audience{c.ep.AppleIssuer},
		IssuedAt: jwt.NewNumericDate(now),
		Expiry:   jwt.NewNumericDate(now.Add(5 * time.Minute)),
	}).Serialize()
}

type appleTokens struct {
	RefreshToken string `json:"refresh_token"`
	IDToken      string `json:"id_token"`
}

// exchange trades the one-time code from the app for a refresh token.
func (c *appleClient) exchange(ctx context.Context, clientID, code string) (appleTokens, error) {
	var out appleTokens
	err := c.post(ctx, c.ep.AppleToken, clientID, url.Values{
		"grant_type": {"authorization_code"},
		"code":       {code},
	}, &out)
	if err == nil && (out.RefreshToken == "" || out.IDToken == "") {
		err = errors.New("apple returned no refresh token")
	}
	return out, err
}

func (c *appleClient) revoke(ctx context.Context, clientID, refreshToken string) error {
	return c.post(ctx, c.ep.AppleRevoke, clientID, url.Values{
		"token":           {refreshToken},
		"token_type_hint": {"refresh_token"},
	}, nil)
}

func (c *appleClient) post(ctx context.Context, endpoint, clientID string, form url.Values, out any) error {
	secret, err := c.clientSecret(clientID)
	if err != nil {
		return fmt.Errorf("sign apple client secret: %w", err)
	}
	form.Set("client_id", clientID)
	form.Set("client_secret", secret)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := providerHTTP.Do(req)
	if err != nil {
		return fmt.Errorf("call apple: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil {
		return fmt.Errorf("read apple response: %w", err)
	}
	if resp.StatusCode != http.StatusOK {
		var e struct {
			Error string `json:"error"`
		}
		_ = json.Unmarshal(body, &e)
		if e.Error == "invalid_grant" { // the code is wrong, used or expired
			return fmt.Errorf("%w: apple says invalid_grant", errBadToken)
		}
		return fmt.Errorf("apple answered %d %q", resp.StatusCode, e.Error)
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(body, out)
}
