// Package secret encrypts and hashes sensitive values before they are stored.
// Both keys live outside the database, so a leaked database is not enough.
package secret

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"fmt"
)

// KeySize is the length of every key, in bytes.
const KeySize = 32

// Box encrypts small values with AES-256-GCM.
type Box struct{ aead cipher.AEAD }

// NewBox returns a Box for a 32-byte key.
func NewBox(key []byte) (*Box, error) {
	if len(key) != KeySize {
		return nil, fmt.Errorf("secret: key must be %d bytes, got %d", KeySize, len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	return &Box{aead}, nil
}

// Seal encrypts plaintext. purpose must be the same when opening it, so a value
// copied into a different column cannot be decrypted there.
func (b *Box) Seal(plaintext []byte, purpose string) []byte {
	nonce := make([]byte, b.aead.NonceSize())
	_, _ = rand.Read(nonce) // never fails: see crypto/rand
	return b.aead.Seal(nonce, nonce, plaintext, []byte(purpose))
}

// Open decrypts a value from Seal.
func (b *Box) Open(sealed []byte, purpose string) ([]byte, error) {
	n := b.aead.NonceSize()
	if len(sealed) < n {
		return nil, errors.New("secret: value is too short")
	}
	return b.aead.Open(nil, sealed[:n], sealed[n:], []byte(purpose))
}

// Hasher makes keyed hashes of identifiers such as ID numbers, which are too
// easy to guess for a plain hash.
type Hasher struct{ key []byte }

// NewHasher returns a Hasher for a 32-byte key.
func NewHasher(key []byte) (*Hasher, error) {
	if len(key) != KeySize {
		return nil, fmt.Errorf("secret: key must be %d bytes, got %d", KeySize, len(key))
	}
	return &Hasher{key}, nil
}

// Hash returns the keyed hash of value. The same value under a different kind
// gives an unrelated hash.
func (h *Hasher) Hash(kind, value string) []byte {
	m := hmac.New(sha256.New, h.key)
	m.Write([]byte(kind + "\x00" + value))
	return m.Sum(nil)
}
