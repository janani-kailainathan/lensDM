package chat

import (
	"context"
	"log/slog"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"

	"lensdm/internal/httpx"
)

// HistoryReader loads paginated room history.
type HistoryReader interface {
	History(ctx context.Context, roomID string, before *Cursor) ([]MessagePacket, error)
}

// UserChecker verifies that a connecting user exists.
type UserChecker interface {
	UserExists(ctx context.Context, userID string) (bool, error)
}

// Handler exposes the chat HTTP endpoints.
type Handler struct {
	hub      *Hub
	history  HistoryReader
	users    UserChecker
	upgrader websocket.Upgrader
	logger   *slog.Logger
}

// NewHandler wires the chat endpoints. allowedOrigins restricts browser
// origins for the WebSocket upgrade: empty means same-host only (requests
// without an Origin header, i.e. native mobile apps, are always allowed);
// "*" allows any origin.
func NewHandler(hub *Hub, history HistoryReader, users UserChecker, allowedOrigins []string, logger *slog.Logger) *Handler {
	return &Handler{
		hub:     hub,
		history: history,
		users:   users,
		logger:  logger,
		upgrader: websocket.Upgrader{
			HandshakeTimeout: 10 * time.Second,
			ReadBufferSize:   1024,
			WriteBufferSize:  1024,
			// Share write buffers between idle connections to keep per-socket
			// memory low.
			WriteBufferPool: &sync.Pool{},
			CheckOrigin:     originChecker(allowedOrigins),
		},
	}
}

func originChecker(allowed []string) func(*http.Request) bool {
	if len(allowed) == 0 {
		return nil // gorilla default: no Origin, or Origin host == Host
	}
	set := make(map[string]struct{}, len(allowed))
	for _, o := range allowed {
		if o == "*" {
			return func(*http.Request) bool { return true }
		}
		set[strings.TrimRight(strings.ToLower(o), "/")] = struct{}{}
	}
	return func(r *http.Request) bool {
		origin := r.Header.Get("Origin")
		if origin == "" {
			return true
		}
		u, err := url.Parse(origin)
		if err != nil {
			return false
		}
		_, ok := set[strings.ToLower(u.Scheme+"://"+u.Host)]
		return ok
	}
}

// ServeWS handles GET /api/v1/chat/ws?user_id=<uuid>.
func (h *Handler) ServeWS(w http.ResponseWriter, r *http.Request) {
	userID, ok := httpx.ParseUUID(r.URL.Query().Get("user_id"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "user_id must be a UUID")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	exists, err := h.users.UserExists(ctx, userID)
	cancel()
	if err != nil {
		h.logger.ErrorContext(r.Context(), "check chat user", "error", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
		return
	}
	if !exists {
		httpx.Error(w, http.StatusNotFound, "user not found")
		return
	}

	conn, err := h.upgrader.Upgrade(w, r, nil)
	if err != nil {
		// Upgrade has already written an HTTP error response.
		h.logger.Debug("websocket upgrade failed", "error", err)
		return
	}
	c := newClient(h.hub, conn, userID)
	if err := h.hub.serve(c); err != nil {
		_ = conn.WriteControl(websocket.CloseMessage,
			websocket.FormatCloseMessage(websocket.CloseTryAgainLater, err.Error()),
			time.Now().Add(writeWait))
		_ = conn.Close()
	}
}

// HistoryResponse is the body of GET /api/v1/chat/history.
type HistoryResponse struct {
	Messages   []MessageView `json:"messages"`
	NextCursor *string       `json:"next_cursor"`
}

// History handles GET /api/v1/chat/history?room_id=<uuid>&cursor=<token>.
// Pass the previous response's next_cursor to page further back; a null
// next_cursor means the beginning of the conversation was reached.
func (h *Handler) History(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	roomID, ok := httpx.ParseUUID(q.Get("room_id"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "room_id must be a UUID")
		return
	}
	var before *Cursor
	if token := q.Get("cursor"); token != "" {
		c, err := ParseCursor(token)
		if err != nil {
			httpx.Error(w, http.StatusBadRequest, err.Error())
			return
		}
		before = &c
	}

	msgs, err := h.history.History(r.Context(), roomID, before)
	if err != nil {
		h.logger.ErrorContext(r.Context(), "load chat history", "error", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
		return
	}

	resp := HistoryResponse{Messages: make([]MessageView, 0, len(msgs))}
	for _, m := range msgs {
		resp.Messages = append(resp.Messages, *h.hub.view(m))
	}
	if len(msgs) == HistoryPageSize {
		last := msgs[len(msgs)-1]
		next := Cursor{CreatedAt: last.CreatedAt, ID: last.ID}.Encode()
		resp.NextCursor = &next
	}
	httpx.WriteJSON(w, http.StatusOK, resp)
}
