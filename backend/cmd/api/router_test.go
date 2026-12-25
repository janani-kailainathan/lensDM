package main

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"lensdm/internal/auth"
	"lensdm/internal/chat"
	"lensdm/internal/connections"
	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/plans"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
	"lensdm/internal/verification"
)

var quiet = slog.New(slog.DiscardHandler)

func do(t *testing.T, h http.Handler, method, path string) *httptest.ResponseRecorder {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(method, path, nil))
	return rec
}

func wantError(t *testing.T, rec *httptest.ResponseRecorder, status int, code httpx.Code) {
	t.Helper()
	var body httpx.ErrorBody
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("body %q is not JSON: %v", rec.Body, err)
	}
	if rec.Code != status || body.Error.Code != code || body.Error.Message == "" {
		t.Errorf("got %d %+v, want %d with code %q", rec.Code, body.Error, status, code)
	}
}

func TestRouterErrorsUseTheStandardFormat(t *testing.T) {
	r := newRouter(routerDeps{logger: quiet, auth: &auth.Service{}, uploads: &storage.Uploads{}, profiles: &profile.Service{}, verify: &verification.Service{}, posts: &posts.Service{}, connections: &connections.Service{}, chat: &chat.Service{}, live: &live.Hub{}, push: &push.Service{}, plans: &plans.Service{}, ping: func(context.Context) error { return nil }})
	wantError(t, do(t, r, "GET", "/nope"), http.StatusNotFound, httpx.CodeNotFound)
	wantError(t, do(t, r, "GET", "/v1/nope"), http.StatusNotFound, httpx.CodeNotFound)
	wantError(t, do(t, r, "POST", "/healthz"), http.StatusMethodNotAllowed, httpx.CodeMethodNotAllowed)
	wantError(t, do(t, r, "GET", "/v1/me"), http.StatusUnauthorized, auth.CodeUnauthenticated)
	wantError(t, do(t, r, "GET", "/v1/me/profile"), http.StatusUnauthorized, auth.CodeUnauthenticated)
	wantError(t, do(t, r, "POST", "/v1/uploads"), http.StatusUnauthorized, auth.CodeUnauthenticated)
	// The old, unauthenticated API must be gone.
	wantError(t, do(t, r, "GET", "/api/v1/feed"), http.StatusNotFound, httpx.CodeNotFound)
}

func TestPanicBecomesInternalError(t *testing.T) {
	h := recoverJSON(quiet)(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { panic("secret detail") }))
	rec := do(t, h, "GET", "/")
	wantError(t, rec, http.StatusInternalServerError, httpx.CodeInternal)
}

func TestHealth(t *testing.T) {
	var pingErr error
	r := newRouter(routerDeps{logger: quiet, auth: &auth.Service{}, uploads: &storage.Uploads{}, profiles: &profile.Service{}, verify: &verification.Service{}, posts: &posts.Service{}, connections: &connections.Service{}, chat: &chat.Service{}, live: &live.Hub{}, push: &push.Service{}, plans: &plans.Service{}, ping: func(context.Context) error { return pingErr }})
	if rec := do(t, r, "GET", "/healthz"); rec.Code != http.StatusOK {
		t.Errorf("healthy: status %d", rec.Code)
	}
	pingErr = errors.New("down")
	if rec := do(t, r, "GET", "/healthz"); rec.Code != http.StatusServiceUnavailable {
		t.Errorf("database down: status %d", rec.Code)
	}
}
