package profile

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/matching"
	"lensdm/internal/storage"
)

// Error codes of this package.
const (
	CodeProfileRequired httpx.Code = "profile_required"
	CodeHandleTaken     httpx.Code = "handle_taken"
	CodeUnderage        httpx.Code = "underage"
	CodeLocked          httpx.Code = "locked_after_verification"
	CodePhotoLimit      httpx.Code = "photo_limit"
	CodeBirthRequired   httpx.Code = "birth_details_required"
	CodeNoHoroscope     httpx.Code = "no_horoscope"
	CodePrivate         httpx.Code = "horoscope_private"
)

// AddPhotoRequest is the body of POST /v1/me/photos.
type AddPhotoRequest struct {
	UploadID string `json:"upload_id"`
}

// OrderPhotosRequest is the body of PUT /v1/me/photos/order.
type OrderPhotosRequest struct {
	PhotoIDs []string `json:"photo_ids"`
}

// PhotosResponse is a person's own photos in order.
type PhotosResponse struct {
	Photos []Photo `json:"photos"`
}

// Routes mounts the endpoints on r, which must require an active session.
func (s *Service) Routes(r chi.Router) {
	r.Put("/me/profile", body(s, func(r *http.Request, in Input) (any, error) {
		session := auth.CurrentSession(r.Context())
		return s.Save(r.Context(), session.AccountID, session.PersonID, in)
	}))
	// For sign-up, so without a profile.
	r.Get("/usernames/free", func(w http.ResponseWriter, r *http.Request) {
		s.answer(w, r)(s.FreeUsername(r.Context(), r.URL.Query().Get("name")))
	})
	r.Group(func(g chi.Router) {
		g.Use(s.RequireProfile)
		g.Get("/me/profile", s.get(func(r *http.Request, me string) (any, error) { return s.loadMine(r.Context(), s.pool, me) }))
		someone := func(f func(ctx context.Context, me, id string) (any, error)) http.HandlerFunc {
			return s.get(func(r *http.Request, me string) (any, error) {
				id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
				if !ok {
					return nil, errNotFound
				}
				return f(r.Context(), me, id)
			})
		}
		g.Get("/profiles/{id}", someone(func(ctx context.Context, me, id string) (any, error) { return s.View(ctx, me, id) }))
		g.Get("/profiles/{id}/horoscope", someone(func(ctx context.Context, me, id string) (any, error) { return s.ViewHoroscope(ctx, me, id) }))
		g.Get("/profiles/{id}/compatibility", someone(func(ctx context.Context, me, id string) (any, error) { return s.Compatibility(ctx, me, id) }))

		g.Get("/compatibility", s.get(func(r *http.Request, me string) (any, error) {
			raw := strings.Split(r.URL.Query().Get("ids"), ",")
			if len(raw) > maxCompared {
				return nil, invalid("ids must name 1 to %d people", maxCompared)
			}
			ids := make([]string, len(raw))
			for i := range raw {
				var ok bool
				if ids[i], ok = httpx.ParseUUID(raw[i]); !ok {
					return nil, invalid("ids must be UUIDs separated by commas")
				}
			}
			return s.CompatibilityWith(r.Context(), me, ids)
		}))
		g.Get("/people", s.get(func(r *http.Request, me string) (any, error) {
			after, limit, ok := httpx.Page(r, 20, 50)
			if !ok {
				return nil, invalid("cursor or limit is not valid; limit is at most 50")
			}
			f, err := peopleFilter(r)
			if err != nil {
				return nil, err
			}
			return s.People(r.Context(), me, f, after, limit)
		}))
		g.Get("/best-fits", s.get(func(r *http.Request, me string) (any, error) {
			return s.BestFits(r.Context(), me, matching.EngineID(r.URL.Query().Get("engine")))
		}))

		g.Get("/me/partner-preferences", s.get(func(r *http.Request, me string) (any, error) { return s.Preferences(r.Context(), me) }))
		g.Put("/me/partner-preferences", body(s, func(r *http.Request, in Preferences) (any, error) {
			return s.SavePreferences(r.Context(), Current(r.Context()), in)
		}))
		g.Get("/me/settings", s.get(func(r *http.Request, me string) (any, error) { return s.Settings(r.Context(), me) }))
		g.Put("/me/settings", body(s, func(r *http.Request, in Settings) (any, error) {
			return s.SaveSettings(r.Context(), Current(r.Context()), in)
		}))
		g.Get("/me/horoscope", s.get(func(r *http.Request, me string) (any, error) { return s.Horoscope(r.Context(), me) }))
		g.Put("/me/horoscope", body(s, func(r *http.Request, in Birth) (any, error) {
			return s.SaveBirth(r.Context(), Current(r.Context()), in)
		}))

		g.Post("/me/photos", body(s, func(r *http.Request, in AddPhotoRequest) (any, error) {
			id, ok := httpx.ParseUUID(in.UploadID)
			if !ok {
				return nil, invalid("upload_id must be a UUID")
			}
			return photos(s.AddPhoto(r.Context(), auth.CurrentSession(r.Context()).AccountID, Current(r.Context()), id))
		}))
		g.Put("/me/photos/order", body(s, func(r *http.Request, in OrderPhotosRequest) (any, error) {
			ids := make([]string, len(in.PhotoIDs))
			for i, raw := range in.PhotoIDs {
				var ok bool
				if ids[i], ok = httpx.ParseUUID(raw); !ok {
					return nil, invalid("photo_ids must be UUIDs")
				}
			}
			return photos(s.OrderPhotos(r.Context(), Current(r.Context()), ids))
		}))
		g.Delete("/me/photos/{photoID}", s.get(func(r *http.Request, me string) (any, error) {
			id, ok := httpx.ParseUUID(chi.URLParam(r, "photoID"))
			if !ok {
				return nil, errNotFound
			}
			return photos(s.RemovePhoto(r.Context(), me, id))
		}))
	})
}

func photos(list []Photo, err error) (any, error) { return PhotosResponse{list}, err }

type profileKey struct{}

// Current returns the profile the request acts for, set by RequireProfile.
func Current(ctx context.Context) string { return ctx.Value(profileKey{}).(string) }

// RequireProfile rejects people who have not made a profile yet. Use it after
// auth.RequireSession.
func (s *Service) RequireProfile(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		id, err := profileOf(r.Context(), s.pool, auth.CurrentSession(r.Context()).AccountID)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), profileKey{}, id)))
	})
}

// get answers with the result of f, for requests without a body.
func (s *Service) get(f func(r *http.Request, me string) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		s.answer(w, r)(f(r, Current(r.Context())))
	}
}

// body reads a JSON body and answers with the result of f.
func body[T any](s *Service, f func(r *http.Request, in T) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var in T
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
			return
		}
		s.answer(w, r)(f(r, in))
	}
}

func (s *Service) answer(w http.ResponseWriter, r *http.Request) func(any, error) {
	return func(out any, err error) {
		if err != nil {
			s.fail(w, r, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, out)
	}
}

func (s *Service) fail(w http.ResponseWriter, r *http.Request, err error) {
	var bad invalidError
	switch {
	case errors.As(err, &bad):
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, bad.Error())
	case errors.Is(err, errNoProfile):
		httpx.Error(w, http.StatusConflict, CodeProfileRequired, "create your profile first")
	case errors.Is(err, errNotFound):
		httpx.Error(w, http.StatusNotFound, httpx.CodeNotFound, err.Error())
	case errors.Is(err, errHandleTaken):
		httpx.Error(w, http.StatusConflict, CodeHandleTaken, err.Error())
	case errors.Is(err, errUnderage):
		httpx.Error(w, http.StatusForbidden, CodeUnderage, err.Error())
	case errors.Is(err, errLocked):
		httpx.Error(w, http.StatusConflict, CodeLocked, err.Error())
	case errors.Is(err, errPhotoLimit):
		httpx.Error(w, http.StatusConflict, CodePhotoLimit, err.Error())
	case errors.Is(err, errMyBirth):
		httpx.Error(w, http.StatusConflict, CodeBirthRequired, err.Error())
	case errors.Is(err, errTheirBirth):
		httpx.Error(w, http.StatusConflict, CodeNoHoroscope, err.Error())
	case errors.Is(err, errPrivate):
		httpx.Error(w, http.StatusForbidden, CodePrivate, err.Error())
	case storage.WriteError(w, err):
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
