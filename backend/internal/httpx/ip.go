package httpx

import (
	"net"
	"net/http"
	"strings"

	"github.com/go-chi/httprate"
)

// ClientIP returns the visitor's address, for rate limits. header is the one our
// proxy always sets; empty means there is no proxy.
func ClientIP(r *http.Request, header string) string {
	if header != "" {
		if ip := strings.TrimSpace(r.Header.Get(header)); ip != "" {
			return httprate.CanonicalizeIP(ip)
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	return httprate.CanonicalizeIP(host)
}
