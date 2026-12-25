package secret

import (
	"bytes"
	"testing"
)

func TestBox(t *testing.T) {
	box, err := NewBox(bytes.Repeat([]byte{1}, KeySize))
	if err != nil {
		t.Fatal(err)
	}
	sealed := box.Seal([]byte("token"), "a")
	if bytes.Contains(sealed, []byte("token")) {
		t.Error("sealed value contains the plaintext")
	}
	if got, err := box.Open(sealed, "a"); err != nil || string(got) != "token" {
		t.Errorf("Open = %q, %v", got, err)
	}
	if _, err := box.Open(sealed, "b"); err == nil {
		t.Error("opened with the wrong purpose")
	}
	other, _ := NewBox(bytes.Repeat([]byte{2}, KeySize))
	if _, err := other.Open(sealed, "a"); err == nil {
		t.Error("opened with the wrong key")
	}
	sealed[len(sealed)-1] ^= 1
	if _, err := box.Open(sealed, "a"); err == nil {
		t.Error("opened a tampered value")
	}
	if _, err := box.Open(nil, "a"); err == nil {
		t.Error("opened an empty value")
	}
	if _, err := NewBox([]byte("short")); err == nil {
		t.Error("accepted a short key")
	}
}

func TestHasher(t *testing.T) {
	h, _ := NewHasher(bytes.Repeat([]byte{1}, KeySize))
	other, _ := NewHasher(bytes.Repeat([]byte{2}, KeySize))
	a := h.Hash("ic", "200012345678")
	if !bytes.Equal(a, h.Hash("ic", "200012345678")) {
		t.Error("same input, different hash")
	}
	if bytes.Equal(a, h.Hash("passport", "200012345678")) || bytes.Equal(a, other.Hash("ic", "200012345678")) {
		t.Error("kind and key must change the hash")
	}
}
