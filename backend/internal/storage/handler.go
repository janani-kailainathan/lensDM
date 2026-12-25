package storage

import (
	"errors"
	"net/http"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
)

// Error codes of this package.
const (
	CodeFileNotAllowed httpx.Code = "file_not_allowed"
	CodeUploadNotFound httpx.Code = "upload_not_found"
	CodeNotUploaded    httpx.Code = "file_not_uploaded"
	CodeTooManyUploads httpx.Code = "too_many_uploads"
)

// UploadRequest is the body of POST /v1/uploads.
type UploadRequest struct {
	Purpose     Purpose `json:"purpose"`
	ContentType string  `json:"content_type"`
	SizeBytes   int64   `json:"size_bytes"`
}

// Routes mounts the endpoint on r, which must require an active session.
func (u *Uploads) Routes(r chi.Router) {
	r.Post("/uploads", func(w http.ResponseWriter, r *http.Request) {
		var req UploadRequest
		if err := httpx.DecodeJSON(w, r, &req); err != nil {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
			return
		}
		out, err := u.Create(r.Context(), auth.CurrentSession(r.Context()).AccountID, req.Purpose, req.ContentType, req.SizeBytes)
		if err != nil {
			if !WriteError(w, err) {
				u.logger.ErrorContext(r.Context(), "create upload", "error", err)
				httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
			}
			return
		}
		httpx.WriteJSON(w, http.StatusOK, out)
	})
}

// WriteError answers with an upload error. It returns false, writing nothing,
// if err is something else.
func WriteError(w http.ResponseWriter, err error) bool {
	switch {
	case errors.Is(err, ErrPurpose):
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
	case errors.Is(err, ErrContentType), errors.Is(err, ErrSize), errors.Is(err, ErrContents):
		httpx.Error(w, http.StatusUnprocessableEntity, CodeFileNotAllowed, err.Error())
	case errors.Is(err, ErrNoUpload):
		httpx.Error(w, http.StatusNotFound, CodeUploadNotFound, err.Error())
	case errors.Is(err, ErrNotUploaded):
		httpx.Error(w, http.StatusConflict, CodeNotUploaded, err.Error())
	case errors.Is(err, ErrTooMany):
		httpx.Error(w, http.StatusTooManyRequests, CodeTooManyUploads, err.Error())
	default:
		return false
	}
	return true
}
