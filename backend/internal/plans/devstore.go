//go:build devlogin

package plans

import (
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"strings"

	"github.com/go-jose/go-jose/v4"
)

// testPurchase reads a purchase from Xcode's test store, where no money is
// paid. Anyone can make one, so only builds with `-tags devlogin` accept them,
// and those refuse to start in production.
func testPurchase(token string) (t transaction, ok bool) {
	head, _, _ := strings.Cut(token, ".")
	raw, err := base64.RawURLEncoding.DecodeString(head)
	var header struct {
		Chain [][]byte `json:"x5c"`
	}
	if err != nil || json.Unmarshal(raw, &header) != nil || len(header.Chain) != 1 { // Apple's have three
		return t, false
	}
	cert, err := x509.ParseCertificate(header.Chain[0])
	if err != nil {
		return t, false
	}
	sig, err := jose.ParseSignedCompact(token, []jose.SignatureAlgorithm{jose.ES256})
	if err != nil {
		return t, false
	}
	payload, err := sig.Verify(cert.PublicKey)
	if err != nil || json.Unmarshal(payload, &t) != nil || t.Environment != "Xcode" || t.ID == "" || t.OriginalID == "" {
		return transaction{}, false
	}
	// Xcode counts from 0 on every simulator, so the IDs are not unique.
	t.ID = "xcode:" + t.AccountID + ":" + t.ID
	t.OriginalID = "xcode:" + t.AccountID + ":" + t.OriginalID
	t.Environment = "Sandbox"
	return t, true
}
