// Package chat implements real-time 1:1 chat over WebSockets.
//
// Live delivery is purely in-memory: the Hub looks up the recipient's socket
// in a map guarded by an RWMutex and hands the frame to its write pump. Every
// message is also queued on a buffered channel that a background worker pool
// drains into Postgres in batches, so database latency never sits on the
// delivery path.
package chat

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"

	"lensdm/internal/storage"
)

const (
	TypeText  = "text"
	TypeImage = "image"

	maxBodyRunes   = 4000
	maxClientIDLen = 64
	sendBufferSize = 64
	eventMessage   = "message"
	eventAck       = "ack"
	eventError     = "error"
)

// roomNamespace seeds deterministic UUIDv5 room ids. Changing it orphans
// every existing room, so treat it as part of the schema.
var roomNamespace = uuid.MustParse("6f1f5c1e-8f0a-4c5b-9a57-3c1d2e4b7a90")

var (
	ErrHubClosed    = errors.New("chat hub is shutting down")
	ErrBackpressure = errors.New("server busy, message not accepted; retry shortly")
)

// MessagePacket is one chat message as it flows through the system.
type MessagePacket struct {
	ID          string
	RoomID      string
	SenderID    string
	RecipientID string
	Type        string
	Body        string
	MediaKey    string
	CreatedAt   time.Time
}

// InboundMessage is the JSON a client sends over the socket.
type InboundMessage struct {
	Type     string `json:"type"`      // "text" | "image"
	To       string `json:"to"`        // recipient user id
	Body     string `json:"body"`      // text, or optional caption for images
	MediaKey string `json:"media_key"` // object key from /upload-url (purpose "chat")
	ClientID string `json:"client_id"` // optional; echoed back in ack/error
}

// MessageView is the JSON representation of a message sent to clients.
type MessageView struct {
	ID          string    `json:"id"`
	RoomID      string    `json:"room_id"`
	SenderID    string    `json:"sender_id"`
	RecipientID string    `json:"recipient_id,omitempty"`
	Type        string    `json:"type"`
	Body        string    `json:"body,omitempty"`
	MediaKey    string    `json:"media_key,omitempty"`
	MediaURL    string    `json:"media_url,omitempty"`
	CreatedAt   time.Time `json:"created_at"`
}

// OutboundFrame is every server → client WebSocket frame.
type OutboundFrame struct {
	Event     string       `json:"event"`               // "message" | "ack" | "error"
	ClientID  string       `json:"client_id,omitempty"` // echoed from the inbound message
	Delivered *bool        `json:"delivered,omitempty"` // ack only: recipient was online
	Message   *MessageView `json:"message,omitempty"`
	Error     string       `json:"error,omitempty"`
}

// Persister accepts messages for asynchronous storage. Enqueue must never
// block; it returns false when the message cannot be accepted.
type Persister interface {
	Enqueue(MessagePacket) bool
}

// RoomID returns the deterministic room id for a pair of users.
func RoomID(a, b string) string {
	if a > b {
		a, b = b, a
	}
	return uuid.NewSHA1(roomNamespace, []byte(a+":"+b)).String()
}

// NewPacket validates an inbound message and stamps it with a time-ordered
// id, its room and the server receive time.
func NewPacket(senderID string, in InboundMessage, now time.Time) (MessagePacket, error) {
	to, err := uuid.Parse(strings.TrimSpace(in.To))
	if err != nil {
		return MessagePacket{}, errors.New(`"to" must be a user id (UUID)`)
	}
	recipient := to.String()
	if recipient == senderID {
		return MessagePacket{}, errors.New("cannot send a message to yourself")
	}
	if utf8.RuneCountInString(in.Body) > maxBodyRunes {
		return MessagePacket{}, fmt.Errorf("body exceeds %d characters", maxBodyRunes)
	}
	if len(in.ClientID) > maxClientIDLen {
		return MessagePacket{}, fmt.Errorf("client_id exceeds %d bytes", maxClientIDLen)
	}

	switch in.Type {
	case TypeText:
		if strings.TrimSpace(in.Body) == "" {
			return MessagePacket{}, errors.New("text messages need a non-empty body")
		}
		if in.MediaKey != "" {
			return MessagePacket{}, errors.New("text messages cannot carry media_key")
		}
	case TypeImage:
		if !storage.ValidKey(in.MediaKey, storage.PurposeChat) || !strings.HasSuffix(in.MediaKey, ".webp") {
			return MessagePacket{}, errors.New(`image messages need a media_key from /api/v1/upload-url (purpose "chat", image/webp)`)
		}
	default:
		return MessagePacket{}, errors.New(`type must be "text" or "image"`)
	}

	id, err := uuid.NewV7()
	if err != nil {
		return MessagePacket{}, fmt.Errorf("generate message id: %w", err)
	}
	return MessagePacket{
		ID:          id.String(),
		RoomID:      RoomID(senderID, recipient),
		SenderID:    senderID,
		RecipientID: recipient,
		Type:        in.Type,
		Body:        in.Body,
		MediaKey:    in.MediaKey,
		// Postgres stores microseconds; truncate so live and stored copies match.
		CreatedAt: now.UTC().Truncate(time.Microsecond),
	}, nil
}

// Hub tracks one live connection per user.
type Hub struct {
	mu      sync.RWMutex
	clients map[string]*Client
	closing bool
	conns   sync.WaitGroup // live read pumps, for graceful shutdown

	persist   Persister
	publicURL func(key string) string
	logger    *slog.Logger
}

// NewHub creates an empty hub.
func NewHub(persist Persister, publicURL func(string) string, logger *slog.Logger) *Hub {
	return &Hub{
		clients:   make(map[string]*Client),
		persist:   persist,
		publicURL: publicURL,
		logger:    logger,
	}
}

// Register makes c the active connection for its user. A previous connection
// for the same user is closed (last login wins).
func (h *Hub) Register(c *Client) error {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.registerLocked(c)
}

func (h *Hub) registerLocked(c *Client) error {
	if h.closing {
		return ErrHubClosed
	}
	if old, ok := h.clients[c.userID]; ok && old != c {
		old.closeSendLocked()
	}
	h.clients[c.userID] = c
	return nil
}

// serve registers c and starts its pumps; the hub tracks the connection
// until its read pump exits.
func (h *Hub) serve(c *Client) error {
	h.mu.Lock()
	if err := h.registerLocked(c); err != nil {
		h.mu.Unlock()
		return err
	}
	h.conns.Add(1)
	h.mu.Unlock()

	go c.writePump()
	go func() {
		defer h.conns.Done()
		c.readPump()
	}()
	return nil
}

// Unregister removes c (if it is still the user's active connection) and
// closes its send channel, which makes the write pump close the socket.
// Safe to call multiple times.
func (h *Hub) Unregister(c *Client) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if cur, ok := h.clients[c.userID]; ok && cur == c {
		delete(h.clients, c.userID)
	}
	c.closeSendLocked()
}

// Online reports the number of connected users.
func (h *Hub) Online() int {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.clients)
}

// Broadcast accepts a validated packet: it is queued for persistence first
// (so a message is never delivered but silently lost), then pushed to the
// recipient's socket if they are online. It never touches the database.
// It reports whether the recipient was online and received it.
func (h *Hub) Broadcast(pkt MessagePacket) (bool, error) {
	if !h.persist.Enqueue(pkt) {
		return false, ErrBackpressure
	}
	frame, err := json.Marshal(OutboundFrame{Event: eventMessage, Message: h.view(pkt)})
	if err != nil {
		return false, fmt.Errorf("encode message: %w", err)
	}
	return h.deliver(pkt.RecipientID, frame), nil
}

// deliver performs a non-blocking hand-off to the user's write pump. A client
// whose buffer is full is too slow to keep up and is disconnected.
func (h *Hub) deliver(userID string, frame []byte) bool {
	h.mu.RLock()
	c, ok := h.clients[userID]
	if !ok {
		h.mu.RUnlock()
		return false
	}
	delivered := c.trySendLocked(frame)
	h.mu.RUnlock()
	if !delivered {
		h.logger.Warn("disconnecting slow chat client", "user_id", userID)
		h.Unregister(c)
	}
	return delivered
}

// sendTo delivers a frame to a specific connection (acks and errors).
func (h *Hub) sendTo(c *Client, frame []byte) {
	h.mu.RLock()
	ok := c.trySendLocked(frame)
	closed := c.closed
	h.mu.RUnlock()
	if !ok && !closed {
		h.Unregister(c)
	}
}

func (h *Hub) view(pkt MessagePacket) *MessageView {
	v := &MessageView{
		ID:          pkt.ID,
		RoomID:      pkt.RoomID,
		SenderID:    pkt.SenderID,
		RecipientID: pkt.RecipientID,
		Type:        pkt.Type,
		Body:        pkt.Body,
		MediaKey:    pkt.MediaKey,
		CreatedAt:   pkt.CreatedAt,
	}
	if pkt.MediaKey != "" {
		v.MediaURL = h.publicURL(pkt.MediaKey)
	}
	return v
}

// Shutdown stops accepting connections, closes every socket with a
// "going away" frame and waits for the read pumps to exit.
func (h *Hub) Shutdown(ctx context.Context) error {
	h.mu.Lock()
	h.closing = true
	for id, c := range h.clients {
		c.closeSendLocked()
		delete(h.clients, id)
	}
	h.mu.Unlock()

	done := make(chan struct{})
	go func() {
		h.conns.Wait()
		close(done)
	}()
	select {
	case <-done:
		return nil
	case <-ctx.Done():
		return fmt.Errorf("waiting for chat connections to close: %w", ctx.Err())
	}
}
