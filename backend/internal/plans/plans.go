// Package plans decides who may use the app: a free month, then a paid plan.
// Payment providers tell us about every payment themselves; what an app says is
// believed only if the provider signed it.
package plans

import (
	"context"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
)

// Paid plans. An App Store product ID ends with ".basic.monthly" or
// ".plus.monthly".
const (
	Basic = "basic"
	Plus  = "plus" // adds AI
)

// Error codes of this package.
const (
	CodePlanRequired  httpx.Code = "plan_required"
	CodePurchaseInUse httpx.Code = "purchase_in_use"
	CodeInvalidProof  httpx.Code = "invalid_purchase"
)

var errInUse = errors.New("this purchase belongs to another lensDM account")

type invalidError string

func (e invalidError) Error() string { return string(e) }

func invalid(format string, args ...any) error { return invalidError(fmt.Sprintf(format, args...)) }

// Service implements the package.
type Service struct {
	pool      *pgxpool.Pool
	logger    *slog.Logger
	bundleIDs []string
	roots     *x509.CertPool
}

// New returns a Service. bundleIDs are our apps. roots is nil except in tests:
// it then trusts only Apple.
func New(pool *pgxpool.Pool, logger *slog.Logger, bundleIDs []string, roots *x509.CertPool) *Service {
	if roots == nil {
		roots = x509.NewCertPool()
		if !roots.AppendCertsFromPEM(appleRoot) {
			panic("apple_root_g3.pem is damaged")
		}
	}
	return &Service{pool, logger, bundleIDs, roots}
}

// Plan is what the person may use now.
type Plan struct {
	Active      bool       `json:"active"`
	Plan        string     `json:"plan"`  // trial, basic, plus or none
	Until       *time.Time `json:"until"` // of the current plan
	Renews      bool       `json:"renews"`
	Grace       bool       `json:"grace"`  // the last payment failed; until is the last chance
	Source      *string    `json:"source"` // who is paid: apple or website
	TrialEndsAt time.Time  `json:"trial_ends_at"`
}

// Plan returns someone's plan.
func (s *Service) Plan(ctx context.Context, accountID string) (Plan, error) {
	p := Plan{Plan: "none"}
	var plan, source *string
	var renews, grace *bool
	var until *time.Time
	err := s.pool.QueryRow(ctx, `
SELECT a.trial_ends_at, s.plan, s.source, s.renews, s.expires_at <= NOW(), GREATEST(s.expires_at, s.grace_until)
FROM accounts a LEFT JOIN LATERAL (
    SELECT * FROM subscriptions s WHERE s.account_id = a.id AND s.refunded_at IS NULL AND GREATEST(s.expires_at, s.grace_until) > NOW()
    ORDER BY s.plan = 'plus' DESC, GREATEST(s.expires_at, s.grace_until) DESC LIMIT 1) s ON TRUE
WHERE a.id = $1`, accountID).Scan(&p.TrialEndsAt, &plan, &source, &renews, &grace, &until)
	if err != nil {
		return p, err
	}
	p.TrialEndsAt = p.TrialEndsAt.UTC()
	switch {
	case plan != nil:
		utc := until.UTC()
		p.Active, p.Plan, p.Until, p.Renews, p.Grace, p.Source = true, *plan, &utc, *renews, *grace, source
	case p.TrialEndsAt.After(time.Now()):
		p.Active, p.Plan, p.Until = true, "trial", &p.TrialEndsAt
	}
	return p, nil
}

// Paid is a subscription on the admin website.
type Paid struct {
	Plan, Source, ExternalID string
	ExpiresAt                time.Time
	GraceUntil, RefundedAt   *time.Time
	Renews, Sandbox          bool
}

// History returns the end of someone's free month and everything they bought.
func (s *Service) History(ctx context.Context, accountID string) (trialEnds time.Time, paid []Paid, err error) {
	if err := s.pool.QueryRow(ctx, `SELECT trial_ends_at FROM accounts WHERE id = $1`, accountID).Scan(&trialEnds); err != nil {
		return trialEnds, nil, err
	}
	rows, err := s.pool.Query(ctx, `
SELECT plan, source, external_id, expires_at, grace_until, refunded_at, renews, sandbox
FROM subscriptions WHERE account_id = $1 ORDER BY expires_at DESC`, accountID)
	if err != nil {
		return trialEnds, nil, err
	}
	paid, err = pgx.CollectRows(rows, pgx.RowToStructByPos[Paid])
	return trialEnds, paid, err
}

// CleanUp forgets free months that ended more than a year ago.
func (s *Service) CleanUp(ctx context.Context) error {
	_, err := s.pool.Exec(ctx, `DELETE FROM used_trials WHERE trial_ends_at < NOW() - INTERVAL '1 year'`)
	return err
}

// Require lets only people with a free month or a paid plan through. It needs a
// session.
func Require(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !auth.CurrentSession(r.Context()).PlanUntil.After(time.Now()) {
			httpx.Error(w, http.StatusPaymentRequired, CodePlanRequired, "the free month or plan has ended")
			return
		}
		next.ServeHTTP(w, r)
	})
}

// ApplePurchase is the body of POST /v1/me/plan/apple.
type ApplePurchase struct {
	SignedTransaction string `json:"signed_transaction"` // StoreKit's jwsRepresentation
}

// Routes mounts the endpoints on r, which must require an active session.
func (s *Service) Routes(r chi.Router) {
	r.Get("/me/plan", func(w http.ResponseWriter, r *http.Request) { s.answer(w, r) })
	r.Post("/me/plan/apple", func(w http.ResponseWriter, r *http.Request) {
		var in ApplePurchase
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			s.fail(w, r, invalid("%s", err))
			return
		}
		if err := s.SubmitApple(r.Context(), auth.CurrentSession(r.Context()).AccountID, in.SignedTransaction); err != nil {
			s.fail(w, r, err)
			return
		}
		s.answer(w, r)
	})
}

// Webhooks mounts the endpoint for Apple's servers. It needs no session: Apple's
// signature proves who is calling.
func (s *Service) Webhooks(r chi.Router) {
	r.Post("/webhooks/apple", func(w http.ResponseWriter, r *http.Request) {
		// Not DecodeJSON: Apple may add fields.
		var in struct {
			SignedPayload string `json:"signedPayload"`
		}
		if err := json.NewDecoder(io.LimitReader(r.Body, httpx.MaxJSONBody)).Decode(&in); err != nil {
			s.fail(w, r, invalid("the body is not valid"))
			return
		}
		if err := s.Notify(r.Context(), in.SignedPayload); err != nil {
			s.logger.WarnContext(r.Context(), "apple notification refused", "error", err)
			s.fail(w, r, err)
			return
		}
		w.WriteHeader(http.StatusOK)
	})
}

func (s *Service) answer(w http.ResponseWriter, r *http.Request) {
	p, err := s.Plan(r.Context(), auth.CurrentSession(r.Context()).AccountID)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, p)
}

func (s *Service) fail(w http.ResponseWriter, r *http.Request, err error) {
	var bad invalidError
	switch {
	case errors.As(err, &bad):
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, bad.Error())
	case errors.Is(err, errForged):
		httpx.Error(w, http.StatusBadRequest, CodeInvalidProof, errForged.Error())
	case errors.Is(err, errInUse):
		httpx.Error(w, http.StatusConflict, CodePurchaseInUse, err.Error())
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
