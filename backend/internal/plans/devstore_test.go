//go:build devlogin

package plans

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"strings"
	"testing"
	"time"

	"github.com/go-jose/go-jose/v4"
)

func TestDevStore(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	cert := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: time.Now(), NotAfter: time.Now().Add(time.Hour)}
	der, err := x509.CreateCertificate(rand.Reader, cert, cert, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	sign := func(environment string) string {
		signer, err := jose.NewSigner(jose.SigningKey{Algorithm: jose.ES256, Key: key},
			(&jose.SignerOptions{}).WithHeader("x5c", []string{base64.StdEncoding.EncodeToString(der)}))
		if err != nil {
			t.Fatal(err)
		}
		body, _ := json.Marshal(map[string]any{
			"transactionId": "0", "originalTransactionId": "0", "appAccountToken": "A", "bundleId": "com.lensdm.app.dev",
			"productId": "com.lensdm.app.dev.basic.monthly", "type": "Auto-Renewable Subscription", "inAppOwnershipType": "PURCHASED",
			"environment": environment, "expiresDate": time.Now().Add(time.Hour).UnixMilli(), "signedDate": time.Now().UnixMilli(),
		})
		sig, err := signer.Sign(body)
		if err != nil {
			t.Fatal(err)
		}
		token, _ := sig.CompactSerialize()
		return token
	}
	s := New(nil, nil, []string{"com.lensdm.app.dev"}, nil)
	good := sign("Xcode")
	got, plan, err := s.openTransaction(good)
	if err != nil || plan != Basic || got.OriginalID != "xcode:A:0" || got.Environment != "Sandbox" {
		t.Errorf("test purchase: %+v, %q, %v", got, plan, err)
	}
	parts, other := strings.Split(good, "."), strings.Split(sign("Production"), ".")
	for why, token := range map[string]string{
		"says it is real": sign("Production"), "says it is a sandbox": sign("Sandbox"),
		"changed": parts[0] + "." + parts[1] + "." + other[2],
	} {
		if _, _, err := s.openTransaction(token); err == nil {
			t.Errorf("%s: accepted", why)
		}
	}
}
