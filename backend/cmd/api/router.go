package main

import (
	"context"
	"log/slog"
	"net/http"
	"runtime/debug"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"

	"lensdm/internal/auth"
	"lensdm/internal/chat"
	"lensdm/internal/connections"
	"lensdm/internal/docs"
	"lensdm/internal/export"
	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/plans"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
	"lensdm/internal/verification"
)

// routerDeps holds everything the HTTP router needs. Keeping route
// registration in one function lets tests walk the real route table (see
// docs_sync_test.go, which keeps docs/openapi.yaml honest).
type routerDeps struct {
	logger      *slog.Logger
	ping        func(context.Context) error
	auth        *auth.Service
	uploads     *storage.Uploads
	profiles    *profile.Service
	verify      *verification.Service
	posts       *posts.Service
	connections *connections.Service
	chat        *chat.Service
	live        *live.Hub
	push        *push.Service
	plans       *plans.Service
	export      *export.Service
}

// healthResponse is the body of GET /healthz.
type healthResponse struct {
	Status  string `json:"status"`
	Version string `json:"version"`
}

func newRouter(d routerDeps) http.Handler {
	router := chi.NewRouter()
	router.Use(middleware.RequestID, recoverJSON(d.logger))
	router.NotFound(func(w http.ResponseWriter, _ *http.Request) {
		httpx.Error(w, http.StatusNotFound, httpx.CodeNotFound, "no such endpoint")
	})
	router.MethodNotAllowed(func(w http.ResponseWriter, _ *http.Request) {
		httpx.Error(w, http.StatusMethodNotAllowed, httpx.CodeMethodNotAllowed, "method not allowed for this endpoint")
	})

	router.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		pingCtx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		resp, code := healthResponse{Status: "ok", Version: version}, http.StatusOK
		if err := d.ping(pingCtx); err != nil {
			resp.Status, code = "database unavailable", http.StatusServiceUnavailable
		}
		httpx.WriteJSON(w, code, resp)
	})

	// Every feature mounts its routes here as it is built.
	router.Route("/v1", func(v1 chi.Router) {
		v1.Use(accessLog(d.logger), middleware.Timeout(requestTimeout))
		d.auth.Routes(v1)
		d.plans.Webhooks(v1)
		// Everyone may have a copy of their data, also suspended or without a plan.
		v1.With(d.auth.RequireSession).Get("/me/export", d.export.ServeHTTP)
		v1.Group(func(app chi.Router) {
			app.Use(d.auth.RequireSession, auth.RequireActive)
			d.plans.Routes(app)
			d.push.Routes(app)
			app.Group(func(paid chi.Router) {
				paid.Use(plans.Require)
				d.uploads.Routes(paid)
				d.profiles.Routes(paid)
				d.verify.Routes(paid)
				paid.Group(func(g chi.Router) {
					g.Use(d.profiles.RequireProfile)
					d.posts.Routes(g)
					d.connections.Routes(g)
					d.chat.Routes(g)
					d.live.Routes(g)
				})
			})
		})
	})

	// API docs (/docs). Compiled in only with `-tags devdocs`; in normal
	// builds this is a no-op and nothing is embedded.
	docs.RegisterRoutes(router, d.logger)

	return router
}

// recoverJSON turns a panic into a logged 500 in the standard error format.
func recoverJSON(logger *slog.Logger) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			defer func() {
				p := recover()
				if p == nil {
					return
				}
				if p == http.ErrAbortHandler { // net/http's own way to drop a connection
					panic(p)
				}
				logger.Error("handler panicked", "panic", p, "path", r.URL.Path,
					"request_id", middleware.GetReqID(r.Context()), "stack", string(debug.Stack()))
				httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
			}()
			next.ServeHTTP(w, r)
		})
	}
}
