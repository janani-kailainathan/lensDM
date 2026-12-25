//go:build devlogin

package auth

import (
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"lensdm/internal/httpx"
)

// DevLogin says that this program accepts sign-ins without Apple or Google.
// Only builds with `-tags devlogin` do, and they refuse to start in production.
const DevLogin = true

type devCredentials struct {
	Name string `json:"name"`
}

// devRoutes adds a sign-in that believes anyone, to try the app before the
// Apple and Google accounts exist. The same name always gets the same account.
func (s *Service) devRoutes(r chi.Router) {
	r.Post("/auth/dev", func(w http.ResponseWriter, r *http.Request) {
		var c devCredentials
		if err := httpx.DecodeJSON(w, r, &c); err != nil {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
			return
		}
		name := strings.ToLower(strings.TrimSpace(c.Name))
		if name == "" || len(name) > 50 {
			httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, "name must have 1 to 50 characters")
			return
		}
		// Google's own IDs are numbers, so "dev:" can never be a real one.
		l := login{provider: Google, identity: identity{Subject: "dev:" + name}}
		var out SignInResponse
		err := pgx.BeginFunc(r.Context(), s.pool, func(tx pgx.Tx) (err error) {
			out, err = s.signIn(r.Context(), tx, l)
			return err
		})
		if err != nil {
			s.fail(w, r, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, out)
	})
}
