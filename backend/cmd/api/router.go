package main

import (
	"context"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"

	"lensdm/internal/chat"
	"lensdm/internal/docs"
	"lensdm/internal/feed"
	"lensdm/internal/httpx"
	"lensdm/internal/matching"
)

// routerDeps holds everything the HTTP router needs. Keeping route
// registration in one function lets tests walk the real route table (see
// docs_sync_test.go, which keeps docs/openapi.yaml honest).
type routerDeps struct {
	logger   *slog.Logger
	ping     func(context.Context) error
	hub      *chat.Hub
	worker   *chat.Worker
	feed     *feed.Handler
	uploads  http.HandlerFunc
	chat     *chat.Handler
	matching *matching.Handler
}

// healthResponse is the body of GET /healthz.
type healthResponse struct {
	Status      string           `json:"status"`
	ChatOnline  int              `json:"chat_online"`
	ChatStorage chat.WorkerStats `json:"chat_storage"`
}

func newRouter(d routerDeps) http.Handler {
	router := chi.NewRouter()
	router.Use(middleware.RequestID, middleware.Recoverer)

	router.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		pingCtx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()
		resp, code := healthResponse{Status: "ok"}, http.StatusOK
		if err := d.ping(pingCtx); err != nil {
			resp.Status, code = "database unavailable", http.StatusServiceUnavailable
		}
		resp.ChatOnline = d.hub.Online()
		resp.ChatStorage = d.worker.Stats()
		httpx.WriteJSON(w, code, resp)
	})

	router.Route("/api/v1", func(api chi.Router) {
		// Plain request/response endpoints get a deadline and access logs.
		api.Group(func(g chi.Router) {
			g.Use(accessLog(d.logger), middleware.Timeout(requestTimeout))
			d.feed.Routes(g)
			g.Post("/upload-url", d.uploads)
			g.Get("/chat/history", d.chat.History)
			d.matching.Routes(g)
		})
		// Long-lived WebSocket: no request timeout.
		api.Get("/chat/ws", d.chat.ServeWS)
	})

	// Local API docs (/docs, /ws-docs). Compiled in only with `-tags devdocs`;
	// in normal builds this is a no-op and nothing is embedded.
	docs.RegisterRoutes(router, d.logger)

	return router
}
