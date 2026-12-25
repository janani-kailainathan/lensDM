package push

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/go-jose/go-jose/v4/jwt"

	"lensdm/internal/secret"
)

// Apple's servers. Apps installed from Xcode use the sandbox; TestFlight and the
// App Store use production.
const (
	AppleProduction = "https://api.push.apple.com"
	AppleSandbox    = "https://api.sandbox.push.apple.com"
)

const (
	tokenLife = 40 * time.Minute // Apple allows 20 to 60
	keepFor   = 24 * time.Hour   // how long Apple keeps trying a phone that is off
)

// errGone means that the app was removed or the token replaced.
var errGone = errors.New("device token no longer works")

// Key signs our requests to Apple's push service.
type Key struct {
	TeamID, KeyID       string
	PEM                 []byte
	Production, Sandbox string // server addresses
}

type apns struct {
	key    Key
	signer jose.Signer
	http   *http.Client

	mu     sync.Mutex
	token  string
	signed time.Time
}

func newAPNs(key Key) (*apns, error) {
	signer, err := secret.AppleSigner(key.KeyID, key.PEM)
	if err != nil {
		return nil, err
	}
	// Go speaks HTTP/2, which Apple requires, whenever the server offers it.
	return &apns{key: key, signer: signer, http: &http.Client{Timeout: 10 * time.Second}}, nil
}

func (a *apns) bearer() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.token != "" && time.Since(a.signed) < tokenLife {
		return a.token, nil
	}
	now := time.Now()
	token, err := jwt.Signed(a.signer).Claims(jwt.Claims{Issuer: a.key.TeamID, IssuedAt: jwt.NewNumericDate(now)}).Serialize()
	if err != nil {
		return "", fmt.Errorf("sign push token: %w", err)
	}
	a.token, a.signed = token, now
	return token, nil
}

type device struct {
	ID, Token, AppID string
	Sandbox          bool
}

// send shows one notification. A later one with the same collapseID replaces it.
func (a *apns) send(ctx context.Context, d device, collapseID string, payload []byte) error {
	token, err := a.bearer()
	if err != nil {
		return err
	}
	host := a.key.Production
	if d.Sandbox {
		host = a.key.Sandbox
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, host+"/3/device/"+d.Token, bytes.NewReader(payload))
	if err != nil {
		return err
	}
	for k, v := range map[string]string{
		"authorization": "bearer " + token, "apns-topic": d.AppID, "apns-push-type": "alert", "apns-priority": "10",
		"apns-expiration": strconv.FormatInt(time.Now().Add(keepFor).Unix(), 10), "apns-collapse-id": collapseID,
	} {
		req.Header.Set(k, v)
	}
	resp, err := a.http.Do(req)
	if err != nil {
		return errors.New("cannot reach Apple's push service") // the real error contains the device token
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<10))
	if resp.StatusCode == http.StatusOK {
		return nil
	}
	var e struct {
		Reason string `json:"reason"`
	}
	_ = json.Unmarshal(body, &e)
	switch {
	case resp.StatusCode == http.StatusGone, e.Reason == "BadDeviceToken", e.Reason == "DeviceTokenNotForTopic", e.Reason == "ExpiredToken":
		return fmt.Errorf("%w: %s", errGone, e.Reason)
	}
	return fmt.Errorf("apple push answered %d %q", resp.StatusCode, e.Reason)
}
