package chat

import (
	"encoding/json"
	"errors"
	"time"

	"github.com/gorilla/websocket"
	"golang.org/x/time/rate"
)

const (
	writeWait     = 10 * time.Second
	pongWait      = 60 * time.Second
	pingPeriod    = (pongWait * 9) / 10
	maxFrameBytes = 16 << 10
	msgsPerSecond = 10
	msgsBurst     = 20
)

// Client is one user's WebSocket connection.
type Client struct {
	hub    *Hub
	conn   *websocket.Conn
	userID string
	send   chan []byte
	closed bool // guarded by hub.mu

	limiter *rate.Limiter // touched only by the read pump
}

func newClient(hub *Hub, conn *websocket.Conn, userID string) *Client {
	return &Client{
		hub:     hub,
		conn:    conn,
		userID:  userID,
		send:    make(chan []byte, sendBufferSize),
		limiter: rate.NewLimiter(msgsPerSecond, msgsBurst),
	}
}

// trySendLocked queues a frame without blocking. Caller holds hub.mu (R or W).
func (c *Client) trySendLocked(frame []byte) bool {
	if c.closed {
		return false
	}
	select {
	case c.send <- frame:
		return true
	default:
		return false
	}
}

// closeSendLocked closes the send channel once. Caller holds hub.mu (W).
func (c *Client) closeSendLocked() {
	if !c.closed {
		c.closed = true
		close(c.send)
	}
}

// readPump reads frames until the socket fails, then unregisters the client.
// It is the only reader of c.conn.
func (c *Client) readPump() {
	defer c.hub.Unregister(c)

	c.conn.SetReadLimit(maxFrameBytes)
	if err := c.conn.SetReadDeadline(time.Now().Add(pongWait)); err != nil {
		return
	}
	c.conn.SetPongHandler(func(string) error {
		return c.conn.SetReadDeadline(time.Now().Add(pongWait))
	})

	for {
		msgType, data, err := c.conn.ReadMessage()
		if err != nil {
			if websocket.IsUnexpectedCloseError(err, websocket.CloseGoingAway, websocket.CloseNormalClosure, websocket.CloseNoStatusReceived) {
				c.hub.logger.Debug("chat socket closed", "user_id", c.userID, "error", err)
			}
			return
		}
		if msgType != websocket.TextMessage {
			c.sendError("", "only JSON text frames are supported")
			continue
		}
		c.handle(data)
	}
}

func (c *Client) handle(data []byte) {
	var in InboundMessage
	if err := json.Unmarshal(data, &in); err != nil {
		c.sendError("", "invalid JSON message")
		return
	}
	if !c.limiter.Allow() {
		c.sendError(in.ClientID, "rate limit exceeded")
		return
	}
	pkt, err := NewPacket(c.userID, in, time.Now())
	if err != nil {
		c.sendError(in.ClientID, err.Error())
		return
	}
	delivered, err := c.hub.Broadcast(pkt)
	if err != nil {
		if !errors.Is(err, ErrBackpressure) {
			c.hub.logger.Error("broadcast chat message", "error", err)
		}
		c.sendError(in.ClientID, err.Error())
		return
	}
	c.sendFrame(OutboundFrame{
		Event:     eventAck,
		ClientID:  in.ClientID,
		Delivered: &delivered,
		Message:   c.hub.view(pkt),
	})
}

func (c *Client) sendError(clientID, msg string) {
	c.sendFrame(OutboundFrame{Event: eventError, ClientID: clientID, Error: msg})
}

func (c *Client) sendFrame(f OutboundFrame) {
	frame, err := json.Marshal(f)
	if err != nil {
		c.hub.logger.Error("encode chat frame", "error", err)
		return
	}
	c.hub.sendTo(c, frame)
}

// writePump is the only writer of c.conn. It exits (closing the socket) when
// the send channel is closed or a write fails.
func (c *Client) writePump() {
	ticker := time.NewTicker(pingPeriod)
	defer func() {
		ticker.Stop()
		_ = c.conn.Close()
	}()

	for {
		select {
		case frame, ok := <-c.send:
			if err := c.conn.SetWriteDeadline(time.Now().Add(writeWait)); err != nil {
				return
			}
			if !ok {
				_ = c.conn.WriteMessage(websocket.CloseMessage,
					websocket.FormatCloseMessage(websocket.CloseGoingAway, "connection closed by server"))
				return
			}
			if err := c.conn.WriteMessage(websocket.TextMessage, frame); err != nil {
				return
			}
		case <-ticker.C:
			if err := c.conn.SetWriteDeadline(time.Now().Add(writeWait)); err != nil {
				return
			}
			if err := c.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}
