package posts

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/profile"
	"lensdm/internal/storage"
)

// CodeDailyLimit means too many posts or reactions in 24 hours.
const CodeDailyLimit httpx.Code = "daily_limit_reached"

const (
	pageSize    = 10
	maxPageSize = 30
)

// ReactionRequest is the body of PUT /v1/posts/{id}/reaction.
type ReactionRequest struct {
	Reaction string `json:"reaction"`
}

// SeenRequest is the body of PUT /v1/activity/seen.
type SeenRequest struct {
	Until time.Time `json:"until"`
}

// Routes mounts the endpoints on r, which must require an active session and a
// profile.
func (s *Service) Routes(r chi.Router) {
	r.Get("/feed", func(w http.ResponseWriter, r *http.Request) {
		s.list(w, r, func(ctx context.Context, me string, after httpx.Cursor, limit int) (List, error) {
			return s.Feed(ctx, me, after, limit)
		})
	})
	r.Get("/posts", func(w http.ResponseWriter, r *http.Request) {
		s.list(w, r, func(ctx context.Context, me string, after httpx.Cursor, limit int) (List, error) {
			return s.Search(ctx, me, r.URL.Query().Get("q"), after, limit)
		})
	})
	r.Get("/likes", func(w http.ResponseWriter, r *http.Request) { s.list(w, r, s.Liked) })
	r.Get("/saved", func(w http.ResponseWriter, r *http.Request) { s.list(w, r, s.Saved) })
	r.Put("/posts/{id}/save", s.change(func(ctx context.Context, me, id string) error { return s.Save(ctx, me, id, true) }))
	r.Delete("/posts/{id}/save", s.change(func(ctx context.Context, me, id string) error { return s.Save(ctx, me, id, false) }))
	r.Put("/profiles/{id}/mute", s.change(func(ctx context.Context, me, id string) error { return s.Mute(ctx, me, id, true) }))
	r.Delete("/profiles/{id}/mute", s.change(func(ctx context.Context, me, id string) error { return s.Mute(ctx, me, id, false) }))
	r.Get("/activity", func(w http.ResponseWriter, r *http.Request) {
		after, limit, ok := httpx.Page(r, 20, 50)
		if !ok {
			s.fail(w, r, invalid("cursor or limit is not valid; limit is at most 50"))
			return
		}
		out, err := s.Activity(r.Context(), profile.Current(r.Context()), after, limit)
		s.answer(w, r, out, err)
	})
	for path, list := range map[string]func(context.Context, string, string, httpx.Cursor, int) (FollowList, error){"/followers": s.Followers, "/following": s.Followed} {
		r.Get(path, func(w http.ResponseWriter, r *http.Request) {
			after, limit, ok := httpx.Page(r, 30, 50)
			if !ok {
				s.fail(w, r, invalid("cursor or limit is not valid; limit is at most 50"))
				return
			}
			out, err := list(r.Context(), profile.Current(r.Context()), r.URL.Query().Get("q"), after, limit)
			s.answer(w, r, out, err)
		})
	}
	r.Put("/activity/seen", func(w http.ResponseWriter, r *http.Request) {
		var in SeenRequest
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			s.fail(w, r, invalid("%s", err))
			return
		}
		if err := s.SeenActivity(r.Context(), profile.Current(r.Context()), in.Until); err != nil {
			s.fail(w, r, err)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	r.Get("/discover", func(w http.ResponseWriter, r *http.Request) {
		out, err := s.Discover(r.Context(), profile.Current(r.Context()))
		s.answer(w, r, out, err)
	})
	r.Post("/posts", s.create)
	r.Get("/posts/{id}", s.withID(func(r *http.Request, me, id string) (any, error) { return s.Get(r.Context(), me, id) }))
	r.Delete("/posts/{id}", func(w http.ResponseWriter, r *http.Request) {
		id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
		err := errNotFound
		if ok {
			err = s.Delete(r.Context(), profile.Current(r.Context()), id)
		}
		if err != nil {
			s.fail(w, r, err)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	r.Put("/posts/{id}/reaction", func(w http.ResponseWriter, r *http.Request) {
		var in ReactionRequest
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			s.fail(w, r, invalid("%s", err))
			return
		}
		s.withID(func(r *http.Request, me, id string) (any, error) {
			if in.Reaction == "" {
				return nil, invalid("reaction is required")
			}
			return s.React(r.Context(), me, id, in.Reaction)
		})(w, r)
	})
	r.Delete("/posts/{id}/reaction", s.withID(func(r *http.Request, me, id string) (any, error) { return s.React(r.Context(), me, id, "") }))

	r.Get("/profiles/{id}/posts", func(w http.ResponseWriter, r *http.Request) {
		id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
		if !ok {
			s.fail(w, r, errNotFound)
			return
		}
		s.list(w, r, func(ctx context.Context, me string, after httpx.Cursor, limit int) (List, error) {
			return s.ByProfile(ctx, me, id, after, limit)
		})
	})
	r.Put("/profiles/{id}/follow", s.withID(func(r *http.Request, me, id string) (any, error) { return s.Follow(r.Context(), me, id, true) }))
	r.Delete("/profiles/{id}/follow", s.withID(func(r *http.Request, me, id string) (any, error) { return s.Follow(r.Context(), me, id, false) }))
}

func (s *Service) create(w http.ResponseWriter, r *http.Request) {
	var in Input
	if err := httpx.DecodeJSON(w, r, &in); err != nil {
		s.fail(w, r, invalid("%s", err))
		return
	}
	ids := []*string{}
	for i := range in.Photos {
		ids = append(ids, &in.Photos[i].UploadID)
	}
	if in.AudioUploadID != "" {
		ids = append(ids, &in.AudioUploadID)
	}
	for _, id := range ids {
		var ok bool
		if *id, ok = httpx.ParseUUID(*id); !ok {
			s.fail(w, r, invalid("upload IDs must be UUIDs"))
			return
		}
	}
	out, err := s.Create(r.Context(), auth.CurrentSession(r.Context()).AccountID, profile.Current(r.Context()), in)
	s.answer(w, r, out, err)
}

func (s *Service) list(w http.ResponseWriter, r *http.Request, f func(ctx context.Context, me string, after httpx.Cursor, limit int) (List, error)) {
	after, limit, ok := httpx.Page(r, pageSize, maxPageSize)
	if !ok {
		s.fail(w, r, invalid("cursor or limit is not valid; limit is at most %d", maxPageSize))
		return
	}
	out, err := f(r.Context(), profile.Current(r.Context()), after, limit)
	s.answer(w, r, out, err)
}

// change answers 204, for requests with nothing to tell.
func (s *Service) change(f func(ctx context.Context, me, id string) error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
		if !ok {
			s.fail(w, r, errNotFound)
			return
		}
		if err := f(r.Context(), profile.Current(r.Context()), id); err != nil {
			s.fail(w, r, err)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}
}

func (s *Service) withID(f func(r *http.Request, me, id string) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
		if !ok {
			s.fail(w, r, errNotFound)
			return
		}
		out, err := f(r, profile.Current(r.Context()), id)
		s.answer(w, r, out, err)
	}
}

func (s *Service) answer(w http.ResponseWriter, r *http.Request, out any, err error) {
	if err != nil {
		s.fail(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, out)
}

func (s *Service) fail(w http.ResponseWriter, r *http.Request, err error) {
	var bad invalidError
	switch {
	case errors.As(err, &bad):
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, bad.Error())
	case errors.Is(err, errNotFound):
		httpx.Error(w, http.StatusNotFound, httpx.CodeNotFound, err.Error())
	case errors.Is(err, errLimit):
		httpx.Error(w, http.StatusTooManyRequests, CodeDailyLimit, err.Error())
	case storage.WriteError(w, err):
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
