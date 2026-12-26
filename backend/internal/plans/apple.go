package plans

import (
	"context"
	"crypto/x509"
	_ "embed" // Apple's root certificate
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/go-jose/go-jose/v4"
	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

// Apple Root CA - G3, from https://www.apple.com/certificateauthority/
//
//go:embed apple_root_g3.pem
var appleRoot []byte

// Marks on the certificates that Apple uses for the App Store. Without checking
// them, any certificate from Apple would do, such as a developer's.
var (
	leafMark         = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 11, 1}
	intermediateMark = asn1.ObjectIdentifier{1, 2, 840, 113635, 100, 6, 2, 1}
)

// errForged means that Apple did not sign this, or not for our app.
var errForged = errors.New("not signed by Apple for this app")

// millis is a time as Apple writes it. Zero = absent.
type millis int64

func (m millis) time() time.Time { return time.UnixMilli(int64(m)).UTC() }

func (m millis) pointer() *time.Time {
	if m == 0 {
		return nil
	}
	t := m.time()
	return &t
}

// transaction is one payment for a subscription.
type transaction struct {
	ID          string `json:"transactionId"`
	OriginalID  string `json:"originalTransactionId"` // the same for every renewal
	AccountID   string `json:"appAccountToken"`       // our account, set by the app
	BundleID    string `json:"bundleId"`
	ProductID   string `json:"productId"`
	Type        string `json:"type"`
	Ownership   string `json:"inAppOwnershipType"`
	Environment string `json:"environment"`
	Expires     millis `json:"expiresDate"`
	Revoked     millis `json:"revocationDate"`
	Upgraded    bool   `json:"isUpgraded"` // replaced by a better plan
	Signed      millis `json:"signedDate"`
	Price       int64  `json:"price"` // in thousandths
	Currency    string `json:"currency"`
}

// renewal says what happens after the current period.
type renewal struct {
	OriginalID string `json:"originalTransactionId"`
	AutoRenew  int    `json:"autoRenewStatus"`
	GraceUntil millis `json:"gracePeriodExpiresDate"`
	Signed     millis `json:"signedDate"`
}

type notification struct {
	Type    string `json:"notificationType"`
	Subtype string `json:"subtype"`
	ID      string `json:"notificationUUID"`
	Data    struct {
		BundleID    string `json:"bundleId"`
		Transaction string `json:"signedTransactionInfo"`
		Renewal     string `json:"signedRenewalInfo"`
	} `json:"data"`
}

// open checks Apple's signature on a token and decodes it into dst.
func (s *Service) open(token string, dst any) error {
	head, _, _ := strings.Cut(token, ".")
	rawHead, err := base64.RawURLEncoding.DecodeString(head)
	if err != nil {
		return errForged
	}
	var header struct {
		Chain [][]byte `json:"x5c"`
	}
	if json.Unmarshal(rawHead, &header) != nil || len(header.Chain) != 3 {
		return errForged
	}
	sig, err := jose.ParseSignedCompact(token, []jose.SignatureAlgorithm{jose.ES256})
	if err != nil {
		return errForged
	}
	// Certificates change, so they must have been valid when Apple signed. The
	// signature below proves that this date is Apple's.
	var date struct {
		Signed millis `json:"signedDate"`
	}
	if json.Unmarshal(sig.UnsafePayloadWithoutVerification(), &date) != nil || date.Signed == 0 {
		return errForged
	}
	leaf, err := checkChain(header.Chain, s.roots, date.Signed.time())
	if err != nil {
		return err
	}
	payload, err := sig.Verify(leaf.PublicKey)
	if err != nil {
		return errForged
	}
	return json.Unmarshal(payload, dst)
}

func checkChain(chain [][]byte, roots *x509.CertPool, at time.Time) (*x509.Certificate, error) {
	leaf, err := x509.ParseCertificate(chain[0])
	if err != nil {
		return nil, errForged
	}
	middle, err := x509.ParseCertificate(chain[1])
	if err != nil {
		return nil, errForged
	}
	between := x509.NewCertPool()
	between.AddCert(middle)
	if _, err := leaf.Verify(x509.VerifyOptions{
		Roots: roots, Intermediates: between, CurrentTime: at, KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageAny},
	}); err != nil {
		return nil, fmt.Errorf("%w: %w", errForged, err)
	}
	if !marked(leaf, leafMark) || !marked(middle, intermediateMark) {
		return nil, errForged
	}
	return leaf, nil
}

func marked(c *x509.Certificate, id asn1.ObjectIdentifier) bool {
	for _, e := range c.Extensions {
		if e.Id.Equal(id) {
			return true
		}
	}
	return false
}

// openTransaction also checks that the payment is for one of our plans.
func (s *Service) openTransaction(token string) (t transaction, plan string, err error) {
	t, isTest := testPurchase(token)
	if !isTest {
		if err := s.open(token, &t); err != nil {
			return t, "", err
		}
	}
	if !slices.Contains(s.bundleIDs, t.BundleID) || (t.Environment != "Production" && t.Environment != "Sandbox") {
		return t, "", errForged
	}
	for _, p := range []string{Basic, Plus} {
		if strings.HasSuffix(t.ProductID, "."+p+".monthly") {
			plan = p
		}
	}
	if plan == "" || t.Type != "Auto-Renewable Subscription" || t.ID == "" || t.OriginalID == "" || t.Expires == 0 {
		return t, "", invalid("this is not a payment for one of our plans")
	}
	if t.Ownership != "" && t.Ownership != "PURCHASED" {
		return t, "", invalid("a plan is for one person and cannot be shared")
	}
	t.AccountID, _ = httpx.ParseUUID(t.AccountID)
	return t, plan, nil
}

// SubmitApple records a purchase that the app received from the App Store, for
// people who just paid or restore an earlier purchase.
func (s *Service) SubmitApple(ctx context.Context, accountID, token string) error {
	t, plan, err := s.openTransaction(token)
	if err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error { return s.apply(ctx, tx, accountID, t, plan, nil) })
}

// Notify handles a message from Apple's servers about a purchase, renewal,
// failed payment or refund. After an error, Apple sends it again later.
func (s *Service) Notify(ctx context.Context, token string) error {
	var n notification
	if err := s.open(token, &n); err != nil {
		return err
	}
	if n.ID == "" {
		return errForged
	}
	if n.Data.Transaction == "" { // a test, or not about one person
		s.logger.Info("apple notification without a payment", "type", n.Type)
		return nil
	}
	t, plan, err := s.openTransaction(n.Data.Transaction)
	if err != nil {
		return err
	}
	var r *renewal
	if n.Data.Renewal != "" {
		r = &renewal{}
		// Apple's sandbox sometimes sends an empty one.
		if err := s.open(n.Data.Renewal, r); err != nil || r.OriginalID != t.OriginalID {
			s.logger.Warn("apple renewal details ignored", "type", n.Type, "error", err)
			r = nil
		}
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		// Only what bookkeeping needs, and nothing that names a person.
		record, err := json.Marshal(map[string]any{
			"type": n.Type, "subtype": n.Subtype, "subscription": t.OriginalID, "transaction": t.ID, "product": t.ProductID,
			"environment": t.Environment, "expires_at": t.Expires.time(), "refunded_at": t.Revoked.pointer(),
			"price_thousandths": t.Price, "currency": t.Currency,
		})
		if err != nil {
			return err
		}
		tag, err := tx.Exec(ctx, `INSERT INTO payment_events (source, event_id, payload, processed_at) VALUES ('apple', $1, $2, NOW()) ON CONFLICT DO NOTHING`, n.ID, record)
		if err != nil || tag.RowsAffected() == 0 { // sent twice
			return err
		}
		return s.apply(ctx, tx, "", t, plan, r)
	})
}

// apply brings a subscription up to date. News can arrive twice, late and in
// any order. accountID is who submitted it, or empty for a notification.
func (s *Service) apply(ctx context.Context, tx pgx.Tx, accountID string, t transaction, plan string, r *renewal) error {
	if t.Upgraded {
		return nil // the payment for the better plan counts
	}
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended('apple:' || $1, 0))`, t.OriginalID); err != nil {
		return err
	}
	var owner, current string
	var expires, signed time.Time
	err := tx.QueryRow(ctx, `SELECT account_id::text, transaction_id, expires_at, signed_at FROM subscriptions WHERE source = 'apple' AND external_id = $1`, t.OriginalID).
		Scan(&owner, &current, &expires, &signed)
	exists := err == nil
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		return err
	}
	if !exists {
		// The account that was signed in when paying. If it was deleted, the
		// person may restore the purchase to their new one.
		if err := tx.QueryRow(ctx, `SELECT COALESCE((SELECT id::text FROM accounts WHERE id = NULLIF($1, '')::uuid), $2)`, t.AccountID, accountID).Scan(&owner); err != nil {
			return err
		}
		if owner == "" {
			s.logger.Warn("apple payment without an account", "subscription", t.OriginalID)
			return nil
		}
	}
	if accountID != "" && owner != accountID {
		return errInUse
	}
	switch {
	case !exists:
	case t.ID == current && t.Signed.time().Before(signed):
		return nil // older news about the same payment, such as from before a refund
	case t.ID != current && !t.Expires.time().After(expires):
		return nil // an earlier payment
	}
	renews, hasRenewal, grace := true, r != nil, (*time.Time)(nil)
	if hasRenewal {
		renews, grace = r.AutoRenew == 1, r.GraceUntil.pointer()
	}
	_, err = tx.Exec(ctx, `
INSERT INTO subscriptions AS s (account_id, plan, source, external_id, transaction_id, expires_at, grace_until, refunded_at, renews, sandbox, signed_at)
VALUES ($1, $2, 'apple', $3, $4, $5, $6, $7, $8, $9, $10)
ON CONFLICT (source, external_id) DO UPDATE SET plan = $2, transaction_id = $4, expires_at = $5, refunded_at = $7, sandbox = $9, signed_at = $10,
    -- Without renewal details, keep what we know about the same payment.
    grace_until = CASE WHEN $11 OR s.transaction_id <> $4 THEN $6 ELSE s.grace_until END,
    renews = CASE WHEN $11 OR s.transaction_id <> $4 THEN $8 ELSE s.renews END,
    updated_at = NOW()`,
		owner, plan, t.OriginalID, t.ID, t.Expires.time(), grace, t.Revoked.pointer(), renews, t.Environment == "Sandbox", t.Signed.time(), hasRenewal)
	return err
}
