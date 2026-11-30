package feed

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/httpx"
	"lensdm/internal/storage"
)

// ObjectChecker confirms an uploaded object exists in object storage.
type ObjectChecker interface {
	ObjectExists(ctx context.Context, key string) (bool, error)
}

// Handler exposes the feed, post and user endpoints.
type Handler struct {
	svc     *Service
	objects ObjectChecker
	logger  *slog.Logger
}

// NewHandler wires a Handler.
func NewHandler(svc *Service, objects ObjectChecker, logger *slog.Logger) *Handler {
	return &Handler{svc: svc, objects: objects, logger: logger}
}

// Routes mounts the handler's endpoints on r (expected prefix: /api/v1).
func (h *Handler) Routes(r chi.Router) {
	r.Get("/feed", h.getFeed)
	r.Post("/posts", h.createPost)
	r.Post("/users", h.createUser)
	r.Put("/users/{userID}/preferences", h.setPreferences)
}

// GET /api/v1/feed?user_id=<uuid>&limit=20&offset=0
func (h *Handler) getFeed(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	userID, ok := httpx.ParseUUID(q.Get("user_id"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "user_id must be a UUID")
		return
	}
	limit, err := intParam(q.Get("limit"), DefaultPageSize)
	if err != nil {
		httpx.Error(w, http.StatusBadRequest, "limit must be an integer")
		return
	}
	offset, err := intParam(q.Get("offset"), 0)
	if err != nil {
		httpx.Error(w, http.StatusBadRequest, "offset must be an integer")
		return
	}

	page, err := h.svc.Feed(r.Context(), userID, limit, offset)
	if err != nil {
		h.fail(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, page)
}

// CreatePostRequest is the body of POST /api/v1/posts.
type CreatePostRequest struct {
	UserID           string    `json:"user_id"`
	Caption          string    `json:"caption"`
	ImageR2Key       *string   `json:"image_r2_key"`
	AudioR2Key       *string   `json:"audio_r2_key"`
	ContentEmbedding []float32 `json:"content_embedding"`
}

// POST /api/v1/posts — called after the client finished its R2 upload(s).
func (h *Handler) createPost(w http.ResponseWriter, r *http.Request) {
	var req CreatePostRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	userID, ok := httpx.ParseUUID(req.UserID)
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "user_id must be a UUID")
		return
	}
	if req.ImageR2Key == nil && req.AudioR2Key == nil {
		httpx.Error(w, http.StatusBadRequest, "image_r2_key or audio_r2_key is required")
		return
	}
	if req.ImageR2Key != nil && !strings.HasSuffix(*req.ImageR2Key, ".webp") {
		httpx.Error(w, http.StatusBadRequest, "image_r2_key must reference an image/webp upload")
		return
	}
	if req.AudioR2Key != nil && !strings.HasSuffix(*req.AudioR2Key, ".aac") {
		httpx.Error(w, http.StatusBadRequest, "audio_r2_key must reference an audio/aac upload")
		return
	}

	for _, key := range []*string{req.ImageR2Key, req.AudioR2Key} {
		if key == nil {
			continue
		}
		if !storage.ValidKey(*key, storage.PurposePost) {
			httpx.Error(w, http.StatusBadRequest, "object keys must come from /api/v1/upload-url with purpose \"post\"")
			return
		}
		exists, err := h.objects.ObjectExists(r.Context(), *key)
		if err != nil {
			h.logger.ErrorContext(r.Context(), "verify uploaded object", "key", *key, "error", err)
			httpx.Error(w, http.StatusBadGateway, "could not verify upload with object storage")
			return
		}
		if !exists {
			httpx.Error(w, http.StatusUnprocessableEntity, "object "+*key+" has not been uploaded")
			return
		}
	}

	post, err := h.svc.CreatePost(r.Context(), NewPost{
		UserID:     userID,
		Caption:    req.Caption,
		ImageR2Key: req.ImageR2Key,
		AudioR2Key: req.AudioR2Key,
		Embedding:  req.ContentEmbedding,
	})
	if err != nil {
		h.fail(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusCreated, post)
}

// CreateUserRequest is the body of POST /api/v1/users.
type CreateUserRequest struct {
	Username    string `json:"username"`
	DisplayName string `json:"display_name"`
}

// POST /api/v1/users
func (h *Handler) createUser(w http.ResponseWriter, r *http.Request) {
	var req CreateUserRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	u, err := h.svc.CreateUser(r.Context(), req.Username, req.DisplayName)
	if err != nil {
		h.fail(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusCreated, u)
}

// PreferencesRequest is the body of PUT /api/v1/users/{userID}/preferences.
type PreferencesRequest struct {
	PreferenceEmbedding []float32 `json:"preference_embedding"`
}

// PUT /api/v1/users/{userID}/preferences
func (h *Handler) setPreferences(w http.ResponseWriter, r *http.Request) {
	userID, ok := httpx.ParseUUID(chi.URLParam(r, "userID"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "user id must be a UUID")
		return
	}
	var req PreferencesRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := h.svc.SetPreferences(r.Context(), userID, req.PreferenceEmbedding); err != nil {
		h.fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Handler) fail(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, ErrInvalidArgument):
		httpx.Error(w, http.StatusBadRequest, err.Error())
	case errors.Is(err, ErrUserNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrUsernameTaken):
		httpx.Error(w, http.StatusConflict, err.Error())
	case errors.Is(err, context.Canceled), errors.Is(err, context.DeadlineExceeded):
		httpx.Error(w, http.StatusServiceUnavailable, "request timed out")
	default:
		h.logger.ErrorContext(r.Context(), "feed request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}

func intParam(raw string, def int) (int, error) {
	if raw == "" {
		return def, nil
	}
	return strconv.Atoi(raw)
}
