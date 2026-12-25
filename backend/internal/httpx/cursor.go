package httpx

import (
	"encoding/base64"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// Cursor marks a place in a list ordered by newest first. Unlike a page number,
// it stays right when new items are added.
type Cursor struct {
	Time time.Time
	ID   string
}

// String encodes the cursor for an app, which only passes it back.
func (c Cursor) String() string {
	return base64.RawURLEncoding.EncodeToString([]byte(strconv.FormatInt(c.Time.UnixMicro(), 10) + " " + c.ID))
}

// Page reads ?cursor= and ?limit=. Without a cursor, it starts at the newest.
func Page(r *http.Request, defaultLimit, maxLimit int) (after Cursor, limit int, ok bool) {
	limit = defaultLimit
	if raw := r.URL.Query().Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > maxLimit {
			return after, 0, false
		}
		limit = n
	}
	after = Cursor{time.Date(9999, 1, 1, 0, 0, 0, 0, time.UTC), "ffffffff-ffff-ffff-ffff-ffffffffffff"}
	raw := r.URL.Query().Get("cursor")
	if raw == "" {
		return after, limit, true
	}
	plain, err := base64.RawURLEncoding.DecodeString(raw)
	if err != nil {
		return after, 0, false
	}
	micros, id, _ := strings.Cut(string(plain), " ")
	n, err := strconv.ParseInt(micros, 10, 64)
	if err != nil || n < 0 || n > after.Time.UnixMicro() {
		return after, 0, false
	}
	after.Time = time.UnixMicro(n).UTC()
	after.ID, ok = ParseUUID(id)
	return after, limit, ok
}

// CutPage removes the extra item that was read to learn whether there are more,
// and returns the cursor for the next page, or nil at the end.
func CutPage[T any](list []T, limit int, at func(T) Cursor) ([]T, *string) {
	if list == nil {
		list = []T{}
	}
	if len(list) <= limit {
		return list, nil
	}
	next := at(list[limit-1]).String()
	return list[:limit], &next
}
