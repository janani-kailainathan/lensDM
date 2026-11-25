package chat

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/gorilla/websocket"
	"golang.org/x/time/rate"
)

var testLogger = slog.New(slog.NewTextHandler(io.Discard, nil))

func publicURL(key string) string { return "https://cdn.example.com/" + key }

type fakePersister struct {
	mu     sync.Mutex
	got    []MessagePacket
	reject bool
}

func (f *fakePersister) Enqueue(p MessagePacket) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.reject {
		return false
	}
	f.got = append(f.got, p)
	return true
}

func (f *fakePersister) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.got)
}

func testClient(h *Hub, userID string, buf int) *Client {
	return &Client{hub: h, userID: userID, send: make(chan []byte, buf), limiter: rate.NewLimiter(rate.Inf, 1)}
}

func mustPacket(t *testing.T, from, to, body string) MessagePacket {
	t.Helper()
	p, err := NewPacket(from, InboundMessage{Type: TypeText, To: to, Body: body}, time.Now())
	if err != nil {
		t.Fatalf("NewPacket: %v", err)
	}
	return p
}

func decodeFrame(t *testing.T, raw []byte) OutboundFrame {
	t.Helper()
	var f OutboundFrame
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatalf("decode frame %s: %v", raw, err)
	}
	return f
}

func TestHubDeliversToOnlineRecipientUnder5ms(t *testing.T) {
	persist := &fakePersister{}
	h := NewHub(persist, publicURL, testLogger)
	alice, bob := uuid.NewString(), uuid.NewString()
	if err := h.Register(testClient(h, alice, 8)); err != nil {
		t.Fatal(err)
	}
	bobClient := testClient(h, bob, 8)
	if err := h.Register(bobClient); err != nil {
		t.Fatal(err)
	}

	pkt := mustPacket(t, alice, bob, "hey bob")
	start := time.Now()
	delivered, err := h.Broadcast(pkt)
	if err != nil || !delivered {
		t.Fatalf("Broadcast delivered=%v err=%v", delivered, err)
	}
	var raw []byte
	select {
	case raw = <-bobClient.send:
	case <-time.After(time.Second):
		t.Fatal("bob never received the message")
	}
	if elapsed := time.Since(start); elapsed > 5*time.Millisecond {
		t.Errorf("in-memory delivery took %v, want < 5ms", elapsed)
	} else {
		t.Logf("in-memory delivery latency: %v", elapsed)
	}

	f := decodeFrame(t, raw)
	if f.Event != eventMessage || f.Message == nil || f.Message.Body != "hey bob" ||
		f.Message.SenderID != alice || f.Message.RoomID != RoomID(alice, bob) {
		t.Errorf("unexpected frame: %+v", f)
	}
	if persist.count() != 1 {
		t.Errorf("persisted %d packets, want 1", persist.count())
	}
}

func TestHubOfflineRecipientIsStillPersisted(t *testing.T) {
	persist := &fakePersister{}
	h := NewHub(persist, publicURL, testLogger)
	delivered, err := h.Broadcast(mustPacket(t, uuid.NewString(), uuid.NewString(), "are you there?"))
	if err != nil {
		t.Fatal(err)
	}
	if delivered {
		t.Error("delivered = true for an offline recipient")
	}
	if persist.count() != 1 {
		t.Errorf("persisted %d, want 1", persist.count())
	}
}

func TestHubBackpressureRejectsWithoutDelivering(t *testing.T) {
	h := NewHub(&fakePersister{reject: true}, publicURL, testLogger)
	alice, bob := uuid.NewString(), uuid.NewString()
	bobClient := testClient(h, bob, 8)
	if err := h.Register(bobClient); err != nil {
		t.Fatal(err)
	}
	if _, err := h.Broadcast(mustPacket(t, alice, bob, "hi")); err != ErrBackpressure {
		t.Fatalf("err = %v, want ErrBackpressure", err)
	}
	select {
	case f := <-bobClient.send:
		t.Fatalf("message delivered despite persistence rejection: %s", f)
	default:
	}
}

func TestHubImageMessageCarriesMediaURL(t *testing.T) {
	h := NewHub(&fakePersister{}, publicURL, testLogger)
	alice, bob := uuid.NewString(), uuid.NewString()
	bobClient := testClient(h, bob, 8)
	if err := h.Register(bobClient); err != nil {
		t.Fatal(err)
	}
	key := "chat/2026/11/25/" + uuid.NewString() + ".webp"
	pkt, err := NewPacket(alice, InboundMessage{Type: TypeImage, To: bob, MediaKey: key}, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := h.Broadcast(pkt); err != nil {
		t.Fatal(err)
	}
	f := decodeFrame(t, <-bobClient.send)
	if f.Message.MediaURL != publicURL(key) {
		t.Errorf("media_url = %q, want %q", f.Message.MediaURL, publicURL(key))
	}
}

func TestHubNewConnectionReplacesOld(t *testing.T) {
	h := NewHub(&fakePersister{}, publicURL, testLogger)
	alice, bob := uuid.NewString(), uuid.NewString()
	first := testClient(h, bob, 8)
	second := testClient(h, bob, 8)
	if err := h.Register(first); err != nil {
		t.Fatal(err)
	}
	if err := h.Register(second); err != nil {
		t.Fatal(err)
	}
	if _, ok := <-first.send; ok {
		t.Error("old connection's send channel should be closed")
	}

	// A late Unregister from the old connection must not evict the new one.
	h.Unregister(first)
	if h.Online() != 1 {
		t.Fatalf("online = %d, want 1", h.Online())
	}
	if delivered, _ := h.Broadcast(mustPacket(t, alice, bob, "to new device")); !delivered {
		t.Error("message not delivered to replacement connection")
	}
}

func TestHubDisconnectsSlowConsumer(t *testing.T) {
	h := NewHub(&fakePersister{}, publicURL, testLogger)
	alice, bob := uuid.NewString(), uuid.NewString()
	slow := testClient(h, bob, 1)
	if err := h.Register(slow); err != nil {
		t.Fatal(err)
	}
	if d, _ := h.Broadcast(mustPacket(t, alice, bob, "1")); !d {
		t.Fatal("first message should fit in the buffer")
	}
	if d, _ := h.Broadcast(mustPacket(t, alice, bob, "2")); d {
		t.Fatal("second message should overflow the buffer")
	}
	if h.Online() != 0 {
		t.Errorf("slow client still registered")
	}
}

func TestHubShutdownRejectsNewClients(t *testing.T) {
	h := NewHub(&fakePersister{}, publicURL, testLogger)
	c := testClient(h, uuid.NewString(), 1)
	if err := h.Register(c); err != nil {
		t.Fatal(err)
	}
	if err := h.Shutdown(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, ok := <-c.send; ok {
		t.Error("send channel not closed on shutdown")
	}
	if err := h.Register(testClient(h, uuid.NewString(), 1)); err != ErrHubClosed {
		t.Errorf("Register after shutdown err = %v, want ErrHubClosed", err)
	}
}

func TestRoomIDIsSymmetricAndStable(t *testing.T) {
	a, b := uuid.NewString(), uuid.NewString()
	if RoomID(a, b) != RoomID(b, a) {
		t.Error("RoomID is not symmetric")
	}
	if RoomID(a, b) == RoomID(a, uuid.NewString()) {
		t.Error("different pairs share a room id")
	}
	if _, err := uuid.Parse(RoomID(a, b)); err != nil {
		t.Errorf("RoomID is not a UUID: %v", err)
	}
}

func TestNewPacketValidation(t *testing.T) {
	me, other := uuid.NewString(), uuid.NewString()
	validKey := "chat/2026/11/25/" + uuid.NewString() + ".webp"
	cases := []struct {
		name string
		in   InboundMessage
		ok   bool
	}{
		{"text ok", InboundMessage{Type: TypeText, To: other, Body: "hi"}, true},
		{"image ok", InboundMessage{Type: TypeImage, To: other, MediaKey: validKey}, true},
		{"bad recipient", InboundMessage{Type: TypeText, To: "bob", Body: "hi"}, false},
		{"self", InboundMessage{Type: TypeText, To: me, Body: "hi"}, false},
		{"blank text", InboundMessage{Type: TypeText, To: other, Body: "   "}, false},
		{"text with media", InboundMessage{Type: TypeText, To: other, Body: "x", MediaKey: validKey}, false},
		{"image foreign url", InboundMessage{Type: TypeImage, To: other, MediaKey: "https://evil/x.webp"}, false},
		{"image post key", InboundMessage{Type: TypeImage, To: other, MediaKey: strings.Replace(validKey, "chat/", "post/", 1)}, false},
		{"image audio key", InboundMessage{Type: TypeImage, To: other, MediaKey: strings.Replace(validKey, ".webp", ".aac", 1)}, false},
		{"unknown type", InboundMessage{Type: "video", To: other, Body: "x"}, false},
		{"too long", InboundMessage{Type: TypeText, To: other, Body: strings.Repeat("a", maxBodyRunes+1)}, false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			p, err := NewPacket(me, tc.in, time.Now())
			if (err == nil) != tc.ok {
				t.Fatalf("err = %v, want ok=%v", err, tc.ok)
			}
			if tc.ok && (p.ID == "" || p.RoomID != RoomID(me, other) || p.RecipientID != other) {
				t.Errorf("bad packet %+v", p)
			}
		})
	}
}

// --- End-to-end over real WebSockets ----------------------------------------

type fakeUsers struct{ unknown string }

func (f fakeUsers) UserExists(_ context.Context, id string) (bool, error) {
	return id != f.unknown, nil
}

type noHistory struct{}

func (noHistory) History(context.Context, string, *Cursor) ([]MessagePacket, error) {
	return nil, nil
}

func dial(t *testing.T, srvURL, userID string) *websocket.Conn {
	t.Helper()
	u := "ws" + strings.TrimPrefix(srvURL, "http") + "/ws?user_id=" + userID
	conn, resp, err := websocket.DefaultDialer.Dial(u, nil)
	if err != nil {
		t.Fatalf("dial %s: %v (resp %v)", userID, err, resp)
	}
	t.Cleanup(func() { conn.Close() })
	return conn
}

func readFrame(t *testing.T, c *websocket.Conn) OutboundFrame {
	t.Helper()
	if err := c.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	_, raw, err := c.ReadMessage()
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	return decodeFrame(t, raw)
}

func waitOnline(t *testing.T, h *Hub, n int) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for h.Online() != n {
		if time.Now().After(deadline) {
			t.Fatalf("online = %d, want %d", h.Online(), n)
		}
		time.Sleep(time.Millisecond)
	}
}

func TestWebSocketEndToEnd(t *testing.T) {
	persist := &fakePersister{}
	hub := NewHub(persist, publicURL, testLogger)
	unknown := uuid.NewString()
	handler := NewHandler(hub, noHistory{}, fakeUsers{unknown: unknown}, nil, testLogger)
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", handler.ServeWS)
	srv := httptest.NewServer(mux)
	defer srv.Close()

	alice, bob := uuid.NewString(), uuid.NewString()
	aliceConn := dial(t, srv.URL, alice)
	bobConn := dial(t, srv.URL, bob)
	waitOnline(t, hub, 2)

	start := time.Now()
	if err := aliceConn.WriteJSON(InboundMessage{Type: TypeText, To: bob, Body: "hello over the wire", ClientID: "c-1"}); err != nil {
		t.Fatal(err)
	}
	got := readFrame(t, bobConn)
	t.Logf("socket-to-socket latency over loopback: %v", time.Since(start))
	if got.Event != eventMessage || got.Message.Body != "hello over the wire" || got.Message.SenderID != alice {
		t.Fatalf("bob got %+v", got)
	}

	ack := readFrame(t, aliceConn)
	if ack.Event != eventAck || ack.ClientID != "c-1" || ack.Delivered == nil || !*ack.Delivered ||
		ack.Message.ID != got.Message.ID {
		t.Fatalf("alice ack %+v", ack)
	}

	// Validation errors come back as error frames and keep the socket open.
	if err := aliceConn.WriteJSON(InboundMessage{Type: "video", To: bob, ClientID: "c-2"}); err != nil {
		t.Fatal(err)
	}
	if e := readFrame(t, aliceConn); e.Event != eventError || e.ClientID != "c-2" {
		t.Fatalf("expected error frame, got %+v", e)
	}
	if persist.count() != 1 {
		t.Errorf("persisted %d, want 1", persist.count())
	}

	// Unknown users are refused before the upgrade.
	resp, err := http.Get(srv.URL + "/ws?user_id=" + unknown)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNotFound {
		t.Errorf("unknown user status = %d, want 404", resp.StatusCode)
	}

	// Shutdown closes live sockets with "going away".
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if err := hub.Shutdown(ctx); err != nil {
		t.Fatal(err)
	}
	if err := bobConn.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	_, _, err = bobConn.ReadMessage()
	if !websocket.IsCloseError(err, websocket.CloseGoingAway) {
		t.Errorf("after shutdown read err = %v, want close 1001", err)
	}
}
