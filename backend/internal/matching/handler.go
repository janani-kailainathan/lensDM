package matching

import (
	"errors"
	"log/slog"
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5"

	"lensdm/internal/astrology"
	"lensdm/internal/astrology/numerology"
	"lensdm/internal/httpx"
)

// Handler serves the birth-details, preferences and matching endpoints.
type Handler struct {
	store    *PGStore
	orch     *Orchestrator
	registry *Registry
	logger   *slog.Logger
}

// NewHandler builds the HTTP handler.
func NewHandler(store *PGStore, orch *Orchestrator, reg *Registry, logger *slog.Logger) *Handler {
	return &Handler{store: store, orch: orch, registry: reg, logger: logger}
}

// Routes mounts the endpoints on r (inside /api/v1).
func (h *Handler) Routes(r chi.Router) {
	r.Put("/users/{userID}/birth-details", h.putBirthDetails)
	r.Get("/users/{userID}/birth-details", h.getBirthDetails)
	r.Put("/users/{userID}/match-preferences", h.putPreferences)
	r.Get("/users/{userID}/match-preferences", h.getPreferences)
	r.Get("/matches/engines", h.engines)
	r.Post("/matches/evaluate", h.evaluate)
}

// BirthDetailsRequest is the body of PUT /users/{userID}/birth-details.
type BirthDetailsRequest struct {
	Gender    string  `json:"gender"`
	FullName  string  `json:"full_name"`
	BirthDate string  `json:"birth_date"`
	BirthTime string  `json:"birth_time"`
	Timezone  string  `json:"timezone"`
	Latitude  float64 `json:"latitude"`
	Longitude float64 `json:"longitude"`
	UTCOffset string  `json:"utc_offset,omitempty"`
}

// PreferencesRequest is the body of PUT /users/{userID}/match-preferences.
type PreferencesRequest struct {
	PreferredEngines []EngineID   `json:"preferred_engines"`
	Dealbreakers     Dealbreakers `json:"dealbreakers"`
	NumerologySystem string       `json:"numerology_system"`
}

// EvaluateRequest is the body of POST /matches/evaluate.
type EvaluateRequest struct {
	RequesterID string     `json:"requester_id"`
	TargetID    string     `json:"target_id"`
	Engines     []EngineID `json:"engines,omitempty"` // overrides the requester's preferred engines
}

// EngineInfo describes a registered engine.
type EngineInfo struct {
	ID      EngineID `json:"id"`
	Version string   `json:"version"`
}

// EnginesResponse is the body of GET /matches/engines.
type EnginesResponse struct {
	Engines []EngineInfo `json:"engines"`
}

func (h *Handler) userID(w http.ResponseWriter, r *http.Request) (string, bool) {
	id, ok := httpx.ParseUUID(chi.URLParam(r, "userID"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "userID must be a UUID")
	}
	return id, ok
}

func (h *Handler) putBirthDetails(w http.ResponseWriter, r *http.Request) {
	id, ok := h.userID(w, r)
	if !ok {
		return
	}
	var req BirthDetailsRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	gender, err := ParseGender(strings.ToLower(strings.TrimSpace(req.Gender)))
	if err != nil {
		h.fail(w, err)
		return
	}
	p, err := h.store.SaveBirthDetails(r.Context(), id, gender, astrology.BirthDetails{
		FullName: req.FullName, BirthDate: req.BirthDate, BirthTime: req.BirthTime,
		Timezone: req.Timezone, Latitude: req.Latitude, Longitude: req.Longitude, UTCOffset: req.UTCOffset,
	})
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, p)
}

func (h *Handler) getBirthDetails(w http.ResponseWriter, r *http.Request) {
	id, ok := h.userID(w, r)
	if !ok {
		return
	}
	ps, err := h.store.BirthProfiles(r.Context(), id)
	if err != nil {
		h.fail(w, err)
		return
	}
	p, found := ps[id]
	if !found {
		httpx.Error(w, http.StatusNotFound, "no birth details for this user")
		return
	}
	httpx.WriteJSON(w, http.StatusOK, p)
}

func (h *Handler) putPreferences(w http.ResponseWriter, r *http.Request) {
	id, ok := h.userID(w, r)
	if !ok {
		return
	}
	var req PreferencesRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	system, err := numerology.ParseSystem(req.NumerologySystem)
	if err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := req.Dealbreakers.Validate(); err != nil {
		h.fail(w, err)
		return
	}
	engines := req.PreferredEngines
	if engines == nil {
		engines = []EngineID{}
	}
	if _, err := h.registry.Resolve(engines); err != nil {
		h.fail(w, err)
		return
	}
	p, err := h.store.SavePreferences(r.Context(), Preferences{UserID: id, PreferredEngines: engines, Dealbreakers: req.Dealbreakers.WithDefaults(), NumerologySystem: system})
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, p)
}

func (h *Handler) getPreferences(w http.ResponseWriter, r *http.Request) {
	id, ok := h.userID(w, r)
	if !ok {
		return
	}
	p, err := h.store.Preferences(r.Context(), id)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, p)
}

func (h *Handler) engines(w http.ResponseWriter, _ *http.Request) {
	resp := EnginesResponse{Engines: []EngineInfo{}}
	for _, id := range h.registry.IDs() {
		m, _ := h.registry.Get(id)
		resp.Engines = append(resp.Engines, EngineInfo{ID: id, Version: m.Version()})
	}
	httpx.WriteJSON(w, http.StatusOK, resp)
}

func (h *Handler) evaluate(w http.ResponseWriter, r *http.Request) {
	var req EvaluateRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	requester, ok1 := httpx.ParseUUID(req.RequesterID)
	target, ok2 := httpx.ParseUUID(req.TargetID)
	if !ok1 || !ok2 {
		httpx.Error(w, http.StatusBadRequest, "requester_id and target_id must be UUIDs")
		return
	}
	report, err := h.orch.EvaluateMatchRequest(r.Context(), requester, target, req.Engines)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, report)
}

// fail maps domain errors to HTTP statuses; anything else is a 500 with the
// detail kept in the server log.
func (h *Handler) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, astrology.ErrNonexistentTime):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	case errors.Is(err, astrology.ErrInvalidBirth), errors.Is(err, ErrInvalid), errors.Is(err, ErrUnknownEngine):
		httpx.Error(w, http.StatusBadRequest, err.Error())
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrNoBirthDetails):
		httpx.Error(w, http.StatusConflict, err.Error())
	default:
		h.logger.Error("matching request failed", "error", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
