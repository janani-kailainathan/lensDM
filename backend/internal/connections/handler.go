package connections

import (
	"context"
	"errors"
	"net/http"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
)

// Error codes of this package.
const (
	CodeVerificationRequired httpx.Code = "verification_required"
	CodeAlreadyMatched       httpx.Code = "already_matched"
	CodeInterestPending      httpx.Code = "interest_pending"
	CodeInterestReceived     httpx.Code = "interest_already_received"
	CodeInterestOnlyFits     httpx.Code = "interest_only_fits"
	CodeInterestTooSoon      httpx.Code = "interest_too_soon"
	CodeInterestClosed       httpx.Code = "interest_closed"
)

const (
	pageSize    = 20
	maxPageSize = 50
)

// SendRequest is the body of POST /v1/interests.
type SendRequest struct {
	ProfileID string `json:"profile_id"`
}

// Routes mounts the endpoints on r, which must require an active session and a
// profile.
func (s *Service) Routes(r chi.Router) {
	r.Post("/interests", func(w http.ResponseWriter, r *http.Request) {
		var in SendRequest
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			s.fail(w, r, invalid("%s", err))
			return
		}
		id, ok := httpx.ParseUUID(in.ProfileID)
		if !ok {
			s.fail(w, r, invalid("profile_id must be a UUID"))
			return
		}
		out, err := s.Send(r.Context(), profile.Current(r.Context()), id)
		s.answer(w, r, out, err)
	})
	r.Get("/interests", s.page(func(r *http.Request, me string, after httpx.Cursor, limit int) (any, error) {
		return s.Interests(r.Context(), me, r.URL.Query().Get("direction"), after, limit)
	}))
	r.Post("/interests/{id}/accept", s.withID(func(ctx context.Context, me, id string) (any, error) { return s.Accept(ctx, me, id) }))
	r.Post("/interests/{id}/decline", s.withID(func(ctx context.Context, me, id string) (any, error) { return s.Decline(ctx, me, id) }))
	r.Post("/interests/{id}/withdraw", s.withID(func(ctx context.Context, me, id string) (any, error) { return s.Withdraw(ctx, me, id) }))

	r.Get("/matches", s.page(func(r *http.Request, me string, after httpx.Cursor, limit int) (any, error) {
		return s.Matches(r.Context(), me, after, limit)
	}))
	r.Delete("/matches/{id}", s.withID(func(ctx context.Context, me, id string) (any, error) { return nil, s.Unmatch(ctx, me, id) }))

	r.Get("/me/blocks", func(w http.ResponseWriter, r *http.Request) {
		out, err := s.Blocks(r.Context(), profile.Current(r.Context()))
		s.answer(w, r, out, err)
	})
	r.Put("/profiles/{id}/block", s.withID(func(ctx context.Context, me, id string) (any, error) { return nil, s.Block(ctx, me, id) }))
	r.Delete("/profiles/{id}/block", s.withID(func(ctx context.Context, me, id string) (any, error) { return nil, s.Unblock(ctx, me, id) }))

	r.Get("/me/reports", func(w http.ResponseWriter, r *http.Request) {
		out, err := s.MyReports(r.Context(), auth.CurrentSession(r.Context()).AccountID)
		s.answer(w, r, out, err)
	})
	r.Post("/reports", func(w http.ResponseWriter, r *http.Request) {
		var in ReportInput
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			s.fail(w, r, invalid("%s", err))
			return
		}
		var ok, postOK, messageOK = false, true, true
		in.ProfileID, ok = httpx.ParseUUID(in.ProfileID)
		if in.PostID != "" {
			in.PostID, postOK = httpx.ParseUUID(in.PostID)
		}
		if in.MessageID != "" {
			in.MessageID, messageOK = httpx.ParseUUID(in.MessageID)
		}
		if !ok || !postOK || !messageOK {
			s.fail(w, r, invalid("profile_id, post_id and message_id must be UUIDs"))
			return
		}
		s.answer(w, r, nil, s.Report(r.Context(), auth.CurrentSession(r.Context()).AccountID, profile.Current(r.Context()), in))
	})
}

func (s *Service) page(f func(r *http.Request, me string, after httpx.Cursor, limit int) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		after, limit, ok := httpx.Page(r, pageSize, maxPageSize)
		if !ok {
			s.fail(w, r, invalid("cursor or limit is not valid; limit is at most %d", maxPageSize))
			return
		}
		out, err := f(r, profile.Current(r.Context()), after, limit)
		s.answer(w, r, out, err)
	}
}

func (s *Service) withID(f func(ctx context.Context, me, id string) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
		if !ok {
			s.fail(w, r, errNotFound)
			return
		}
		out, err := f(r.Context(), profile.Current(r.Context()), id)
		s.answer(w, r, out, err)
	}
}

// answer writes out, or nothing (204) if there is nothing to say.
func (s *Service) answer(w http.ResponseWriter, r *http.Request, out any, err error) {
	switch {
	case err != nil:
		s.fail(w, r, err)
	case out == nil:
		w.WriteHeader(http.StatusNoContent)
	default:
		httpx.WriteJSON(w, http.StatusOK, out)
	}
}

func (s *Service) fail(w http.ResponseWriter, r *http.Request, err error) {
	var bad invalidError
	switch {
	case errors.As(err, &bad):
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, bad.Error())
	case errors.Is(err, errNotFound):
		httpx.Error(w, http.StatusNotFound, httpx.CodeNotFound, err.Error())
	case errors.Is(err, errUnverified):
		httpx.Error(w, http.StatusForbidden, CodeVerificationRequired, err.Error())
	case errors.Is(err, errMatched):
		httpx.Error(w, http.StatusConflict, CodeAlreadyMatched, err.Error())
	case errors.Is(err, errPending):
		httpx.Error(w, http.StatusConflict, CodeInterestPending, err.Error())
	case errors.Is(err, errTheyAsked):
		httpx.Error(w, http.StatusConflict, CodeInterestReceived, err.Error())
	case errors.Is(err, errOnlyFits):
		httpx.Error(w, http.StatusConflict, CodeInterestOnlyFits, err.Error())
	case errors.Is(err, errTooSoon):
		httpx.Error(w, http.StatusConflict, CodeInterestTooSoon, err.Error())
	case errors.Is(err, errNotPending):
		httpx.Error(w, http.StatusConflict, CodeInterestClosed, err.Error())
	case errors.Is(err, errDailyLimit):
		httpx.Error(w, http.StatusTooManyRequests, posts.CodeDailyLimit, err.Error())
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
