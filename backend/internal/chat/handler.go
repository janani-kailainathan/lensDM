package chat

import (
	"errors"
	"net/http"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/auth"
	"lensdm/internal/connections"
	"lensdm/internal/httpx"
	"lensdm/internal/profile"
	"lensdm/internal/storage"
)

// CodeChatUnavailable means that the other person lost their verification.
const CodeChatUnavailable httpx.Code = "chat_unavailable"

const (
	pageSize    = 30
	maxPageSize = 100
)

// ReadRequest is the body of PUT /v1/conversations/{id}/read.
type ReadRequest struct {
	MessageID string `json:"message_id"`
}

// Routes mounts the endpoints on r, which must require an active session and a
// profile.
func (s *Service) Routes(r chi.Router) {
	r.Get("/conversations", s.do(func(w http.ResponseWriter, r *http.Request, me, _ string) (any, error) {
		after, limit, ok := httpx.Page(r, pageSize, maxPageSize)
		if !ok {
			return nil, errPage
		}
		return s.Conversations(r.Context(), me, after, limit)
	}))
	r.Get("/conversations/{id}", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		return s.Conversation(r.Context(), me, id)
	}))
	r.Get("/conversations/{id}/messages", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		after, limit, ok := httpx.Page(r, pageSize, maxPageSize)
		if !ok {
			return nil, errPage
		}
		return s.Messages(r.Context(), me, id, after, limit)
	}))
	r.Post("/conversations/{id}/messages", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		var in SendInput
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			return nil, invalid("%s", err)
		}
		var ok, uploadOK = false, true
		in.ClientID, ok = httpx.ParseUUID(in.ClientID)
		if in.UploadID != "" {
			in.UploadID, uploadOK = httpx.ParseUUID(in.UploadID)
		}
		if !ok || !uploadOK {
			return nil, invalid("client_id and upload_id must be UUIDs")
		}
		return s.Send(r.Context(), auth.CurrentSession(r.Context()).AccountID, me, id, in)
	}))
	r.Put("/conversations/{id}/read", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		var in ReadRequest
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			return nil, invalid("%s", err)
		}
		message, ok := httpx.ParseUUID(in.MessageID)
		if !ok {
			return nil, invalid("message_id must be a UUID")
		}
		return nil, s.Read(r.Context(), me, id, message)
	}))
	r.Get("/messages/{id}", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		return s.Message(r.Context(), me, id)
	}))
	r.Put("/messages/{id}/like", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		return nil, s.Like(r.Context(), me, id, true)
	}))
	r.Delete("/messages/{id}/like", s.do(func(w http.ResponseWriter, r *http.Request, me, id string) (any, error) {
		return nil, s.Like(r.Context(), me, id, false)
	}))
}

var errPage = invalid("cursor or limit is not valid; limit is at most %d", maxPageSize)

// do reads the ID in the path, if there is one, and writes the answer: 204 if
// there is nothing to say.
func (s *Service) do(f func(w http.ResponseWriter, r *http.Request, me, id string) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id := chi.URLParam(r, "id")
		if id != "" {
			var ok bool
			if id, ok = httpx.ParseUUID(id); !ok {
				s.fail(w, r, errNotFound)
				return
			}
		}
		out, err := f(w, r, profile.Current(r.Context()), id)
		switch {
		case err != nil:
			s.fail(w, r, err)
		case out == nil:
			w.WriteHeader(http.StatusNoContent)
		default:
			httpx.WriteJSON(w, http.StatusOK, out)
		}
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
		httpx.Error(w, http.StatusForbidden, connections.CodeVerificationRequired, err.Error())
	case errors.Is(err, errUnavailable):
		httpx.Error(w, http.StatusConflict, CodeChatUnavailable, err.Error())
	case errors.Is(err, errTooFast):
		httpx.Error(w, http.StatusTooManyRequests, auth.CodeRateLimited, err.Error())
	case storage.WriteError(w, err):
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
