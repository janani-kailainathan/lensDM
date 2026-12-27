// Package live sends events to open apps over WebSockets. It keeps nothing:
// everything is saved in Postgres first, and an app that was disconnected loads
// what it missed over HTTP.
package live

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"slices"
	"sync"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/gorilla/websocket"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/httpx"
	"lensdm/internal/profile"
)

const (
	writeWait      = 10 * time.Second
	pongWait       = 60 * time.Second
	pingEvery      = 45 * time.Second
	recheckEvery   = time.Minute
	typingEvery    = 2 * time.Second
	maxFrameBytes  = 1 << 10
	sendBuffer     = 32
	maxPerProfile  = 5
	handshakeLimit = 10 * time.Second
)

// Event is what the server sends. The app ignores types it does not know.
type Event struct {
	Type string `json:"type"`
	Data any    `json:"data"`
}

// Incoming is what an app may send: only that its user is typing.
type Incoming struct {
	Type           string `json:"type"`
	ConversationID string `json:"conversation_id"`
}

// Hub knows every open connection.
type Hub struct {
	pool     *pgxpool.Pool
	logger   *slog.Logger
	upgrader websocket.Upgrader
	onTyping func(ctx context.Context, me, conversationID string)

	mu      sync.Mutex
	clients map[string][]*client // by profile, oldest first
	closed  bool
	wg      sync.WaitGroup
}

type client struct {
	conn               *websocket.Conn
	profileID, session string
	send               chan []byte
	done               chan struct{}
	stop               func() // asks the writer to say goodbye and close
}

// NewHub returns a Hub.
func NewHub(pool *pgxpool.Pool, logger *slog.Logger) *Hub {
	return &Hub{
		pool: pool, logger: logger, clients: map[string][]*client{},
		onTyping: func(context.Context, string, string) {},
		// Browsers are refused unless the page is on our own host.
		upgrader: websocket.Upgrader{
			HandshakeTimeout: handshakeLimit, ReadBufferSize: 1024, WriteBufferSize: 1024, WriteBufferPool: &sync.Pool{},
		},
	}
}

// OnTyping sets who handles typing. Call it before serving.
func (h *Hub) OnTyping(f func(ctx context.Context, me, conversationID string)) { h.onTyping = f }

// Routes mounts the connection on r, which must require an active session and a
// profile.
func (h *Hub) Routes(r chi.Router) {
	r.Get("/live", func(w http.ResponseWriter, r *http.Request) {
		if !websocket.IsWebSocketUpgrade(r) {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, "this endpoint needs a WebSocket connection")
			return
		}
		conn, err := h.upgrader.Upgrade(w, r, nil)
		if err != nil {
			return // Upgrade has answered
		}
		c := &client{
			conn: conn, profileID: profile.Current(r.Context()), session: auth.CurrentSession(r.Context()).ID,
			send: make(chan []byte, sendBuffer), done: make(chan struct{}),
		}
		c.stop = sync.OnceFunc(func() { close(c.done) })
		h.add(c)
	})
}

func (h *Hub) add(c *client) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed {
		c.stop()
	}
	list := append(h.clients[c.profileID], c)
	if len(list) > maxPerProfile {
		list[0].stop()
		list = slices.Clone(list[1:])
	}
	h.clients[c.profileID] = list
	h.wg.Add(2)
	go func() { defer h.wg.Done(); c.write() }()
	go func() { defer h.wg.Done(); h.read(c) }()
}

func (h *Hub) remove(c *client) {
	c.stop()
	h.mu.Lock()
	defer h.mu.Unlock()
	list := slices.DeleteFunc(slices.Clone(h.clients[c.profileID]), func(o *client) bool { return o == c })
	if len(list) == 0 {
		delete(h.clients, c.profileID)
	} else {
		h.clients[c.profileID] = list
	}
}

// Online says whether this person has the app open.
func (h *Hub) Online(profileID string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.clients[profileID]) > 0
}

// active remembers when someone last had the app open.
func (h *Hub) active(profileID string) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if _, err := h.pool.Exec(ctx, `UPDATE profiles SET last_active_at = NOW() WHERE id = $1`, profileID); err != nil {
		h.logger.Error("save last activity", "error", err)
	}
}

// Send passes an event to every open app of these people. It never waits: an
// app that cannot keep up is disconnected, and catches up when it reconnects.
func (h *Hub) Send(kind string, data any, profileIDs ...string) {
	frame, err := json.Marshal(Event{kind, data})
	if err != nil {
		h.logger.Error("encode live event", "type", kind, "error", err)
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, id := range profileIDs {
		for _, c := range h.clients[id] {
			select {
			case c.send <- frame:
			default:
				c.stop()
			}
		}
	}
}

// read is the only reader of the connection.
func (h *Hub) read(c *client) {
	defer h.active(c.profileID)
	defer h.remove(c)
	h.active(c.profileID)
	c.conn.SetReadLimit(maxFrameBytes)
	alive := func(string) error { return c.conn.SetReadDeadline(time.Now().Add(pongWait)) }
	_ = alive("")
	c.conn.SetPongHandler(alive)
	var lastTyping time.Time
	for {
		_, raw, err := c.conn.ReadMessage()
		if err != nil {
			return
		}
		var in Incoming
		if json.Unmarshal(raw, &in) != nil || in.Type != "typing" || time.Since(lastTyping) < typingEvery {
			continue
		}
		id, ok := httpx.ParseUUID(in.ConversationID)
		if !ok {
			continue
		}
		lastTyping = time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		h.onTyping(ctx, c.profileID, id)
		cancel()
	}
}

// write is the only writer of the connection. It closes it at the end, which
// also ends read.
func (c *client) write() {
	defer c.conn.Close()
	ping := time.NewTicker(pingEvery)
	defer ping.Stop()
	put := func(kind int, data []byte) bool {
		_ = c.conn.SetWriteDeadline(time.Now().Add(writeWait))
		return c.conn.WriteMessage(kind, data) == nil
	}
	for {
		select {
		case <-c.done:
			put(websocket.CloseMessage, websocket.FormatCloseMessage(websocket.CloseGoingAway, ""))
			return
		case frame := <-c.send:
			if !put(websocket.TextMessage, frame) {
				return
			}
		case <-ping.C:
			if !put(websocket.PingMessage, nil) {
				return
			}
		}
	}
}

// Run disconnects people who signed out, were suspended, deleted their account
// or have no plan any more, until ctx is cancelled.
func (h *Hub) Run(ctx context.Context) {
	ticker := time.NewTicker(recheckEvery)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := h.Recheck(ctx); err != nil && ctx.Err() == nil {
				h.logger.Error("recheck live sessions", "error", err)
			}
		}
	}
}

// Recheck does one round of what Run does.
func (h *Hub) Recheck(ctx context.Context) error {
	var open []*client
	h.mu.Lock()
	for _, list := range h.clients {
		open = append(open, list...)
	}
	h.mu.Unlock()
	if len(open) == 0 {
		return nil // lets the database sleep
	}
	ids := make([]string, len(open))
	for i, c := range open {
		ids[i] = c.session
	}
	rows, err := h.pool.Query(ctx, `
SELECT s.id::text FROM sessions s JOIN accounts a ON a.id = s.account_id
WHERE s.id = ANY ($1::uuid[]) AND s.expires_at > NOW() AND a.status = 'active' AND a.plan_until > NOW()`, ids)
	if err != nil {
		return err
	}
	good, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return err
	}
	valid := make(map[string]bool, len(good))
	for _, id := range good {
		valid[id] = true
	}
	for _, c := range open {
		if !valid[c.session] {
			c.stop()
		}
	}
	return nil
}

// Close disconnects everyone and refuses new connections. Apps reconnect to the
// new version of the server.
func (h *Hub) Close() {
	h.mu.Lock()
	h.closed = true
	for _, list := range h.clients {
		for _, c := range list {
			c.stop()
		}
	}
	h.mu.Unlock()
	h.wg.Wait() // short: every write has a deadline
}
