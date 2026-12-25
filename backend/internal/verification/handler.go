package verification

import (
	"errors"
	"net/http"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/profile"
	"lensdm/internal/storage"
)

// Error codes of this package.
const (
	CodePhotoRequired httpx.Code = "profile_photo_required"
	CodeCodeExpired   httpx.Code = "verification_code_expired"
	CodePending       httpx.Code = "verification_pending"
	CodeAlready       httpx.Code = "already_verified"
)

// Routes mounts the endpoints on r, which must require an active session.
func (s *Service) Routes(r chi.Router) {
	r.Get("/me/verification", func(w http.ResponseWriter, r *http.Request) {
		out, err := s.Status(r.Context(), auth.CurrentSession(r.Context()).PersonID)
		s.answer(w, r, out, err)
	})
	r.Post("/me/verification/code", func(w http.ResponseWriter, r *http.Request) {
		out, err := s.NewCode(r.Context(), auth.CurrentSession(r.Context()).PersonID)
		s.answer(w, r, out, err)
	})
	r.Post("/me/verification", func(w http.ResponseWriter, r *http.Request) {
		var in Input
		if err := httpx.DecodeJSON(w, r, &in); err != nil {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
			return
		}
		for name, id := range map[string]*string{"front_upload_id": &in.FrontUploadID, "back_upload_id": &in.BackUploadID, "video_upload_id": &in.VideoUploadID} {
			if id == &in.BackUploadID && *id == "" {
				continue
			}
			var ok bool
			if *id, ok = httpx.ParseUUID(*id); !ok {
				httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, name+" must be a UUID")
				return
			}
		}
		session := auth.CurrentSession(r.Context())
		out, err := s.Submit(r.Context(), session.AccountID, session.PersonID, in)
		s.answer(w, r, out, err)
	})
}

func (s *Service) answer(w http.ResponseWriter, r *http.Request, out any, err error) {
	switch {
	case err == nil:
		httpx.WriteJSON(w, http.StatusOK, out)
	case IsInvalid(err):
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
	case errors.Is(err, errNoProfile):
		httpx.Error(w, http.StatusConflict, profile.CodeProfileRequired, err.Error())
	case errors.Is(err, errNoPhoto):
		httpx.Error(w, http.StatusConflict, CodePhotoRequired, err.Error())
	case errors.Is(err, errCode):
		httpx.Error(w, http.StatusConflict, CodeCodeExpired, err.Error())
	case errors.Is(err, errPending):
		httpx.Error(w, http.StatusConflict, CodePending, err.Error())
	case errors.Is(err, errAlready):
		httpx.Error(w, http.StatusConflict, CodeAlready, err.Error())
	case errors.Is(err, errTooMany):
		httpx.Error(w, http.StatusTooManyRequests, auth.CodeRateLimited, err.Error())
	case storage.WriteError(w, err):
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
