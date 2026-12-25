package auth

import (
	"context"
	"errors"
	"net"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/httprate"

	"lensdm/internal/httpx"
)

// Error codes of this package.
const (
	CodeUnauthenticated     httpx.Code = "unauthenticated"
	CodeInvalidSignIn       httpx.Code = "invalid_sign_in"
	CodeAccountBanned       httpx.Code = "account_banned"
	CodeAccountNotActive    httpx.Code = "account_not_active"
	CodeLoginMethodInUse    httpx.Code = "login_method_in_use"
	CodeProviderUnavailable httpx.Code = "provider_unavailable"
	CodeRateLimited         httpx.Code = "rate_limited"
)

// Many Sri Lankan phones share one address through their mobile network, so
// this stops floods without locking out ordinary users.
const signInsPerMinute = 60

// Routes mounts the endpoints on r (inside /v1).
func (s *Service) Routes(r chi.Router) {
	r.Group(func(g chi.Router) {
		g.Use(httprate.Limit(signInsPerMinute, time.Minute,
			httprate.WithKeyFuncs(func(r *http.Request) (string, error) { return s.clientIP(r), nil }),
			httprate.WithLimitHandler(func(w http.ResponseWriter, _ *http.Request) {
				httpx.Error(w, http.StatusTooManyRequests, CodeRateLimited, "too many sign-in attempts; try again in a minute")
			})))
		g.Post("/auth/apple", s.handleSignIn(Apple))
		g.Post("/auth/google", s.handleSignIn(Google))
	})
	r.Group(func(g chi.Router) {
		g.Use(s.RequireSession)
		g.Post("/auth/sign-out", s.handleSignOut)
		// These work for suspended accounts too: Apple requires that anyone can
		// delete their account.
		g.Get("/me", s.handleMe)
		g.Delete("/me", s.handleDelete)
		g.With(RequireActive).Post("/me/login-methods/apple", s.handleAddMethod(Apple))
		g.With(RequireActive).Post("/me/login-methods/google", s.handleAddMethod(Google))
	})
}

func (s *Service) clientIP(r *http.Request) string {
	if s.ipHeader != "" {
		if ip := strings.TrimSpace(r.Header.Get(s.ipHeader)); ip != "" {
			return httprate.CanonicalizeIP(ip)
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	return httprate.CanonicalizeIP(host)
}

type sessionKey struct{}

// CurrentSession returns the session set by RequireSession.
func CurrentSession(ctx context.Context) Session {
	return ctx.Value(sessionKey{}).(Session)
}

// RequireSession rejects requests without a valid session token.
func (s *Service) RequireSession(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		scheme, token, _ := strings.Cut(r.Header.Get("Authorization"), " ")
		if !strings.EqualFold(scheme, "Bearer") || token == "" {
			s.fail(w, r, errUnauthenticated)
			return
		}
		session, err := s.Authenticate(r.Context(), token)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), sessionKey{}, session)))
	})
}

// RequireActive rejects suspended and banned accounts. Use it after
// RequireSession on everything except /me and signing out.
func RequireActive(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if CurrentSession(r.Context()).Status != statusActive {
			httpx.Error(w, http.StatusForbidden, CodeAccountNotActive, "this account is suspended or banned")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func decodeCredentials(w http.ResponseWriter, r *http.Request, p Provider) (Credentials, bool) {
	var c Credentials
	if err := httpx.DecodeJSON(w, r, &c); err != nil {
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, err.Error())
		return c, false
	}
	if c.IDToken == "" || c.Nonce == "" || (p == Apple && c.AuthorizationCode == "") {
		httpx.Error(w, http.StatusBadRequest, httpx.CodeInvalidRequest, "id_token and nonce are required, and authorization_code for Apple")
		return c, false
	}
	return c, true
}

func (s *Service) handleSignIn(p Provider) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, ok := decodeCredentials(w, r, p)
		if !ok {
			return
		}
		out, err := s.SignIn(r.Context(), p, c)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		httpx.WriteJSON(w, http.StatusOK, out)
	}
}

func (s *Service) handleAddMethod(p Provider) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, ok := decodeCredentials(w, r, p)
		if !ok {
			return
		}
		out, err := s.AddLoginMethod(r.Context(), CurrentSession(r.Context()).AccountID, p, c)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		httpx.WriteJSON(w, http.StatusOK, out)
	}
}

func (s *Service) handleMe(w http.ResponseWriter, r *http.Request) {
	out, err := loadAccount(r.Context(), s.pool, CurrentSession(r.Context()).AccountID)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	httpx.WriteJSON(w, http.StatusOK, out)
}

func (s *Service) handleSignOut(w http.ResponseWriter, r *http.Request) {
	if err := s.SignOut(r.Context(), CurrentSession(r.Context()).ID); err != nil {
		s.fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) handleDelete(w http.ResponseWriter, r *http.Request) {
	if err := s.DeleteAccount(r.Context(), CurrentSession(r.Context()).AccountID); err != nil {
		s.fail(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Service) fail(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, errUnauthenticated):
		w.Header().Set("WWW-Authenticate", "Bearer")
		httpx.Error(w, http.StatusUnauthorized, CodeUnauthenticated, "sign in first")
	case errors.Is(err, errBadToken):
		// The reason helps us, and would help an attacker, so only log it.
		s.logger.WarnContext(r.Context(), "sign-in rejected", "error", err)
		httpx.Error(w, http.StatusUnauthorized, CodeInvalidSignIn, "Apple or Google sign-in could not be confirmed; try again")
	case errors.Is(err, errBanned):
		httpx.Error(w, http.StatusForbidden, CodeAccountBanned, "this person may not use lensDM")
	case errors.Is(err, errMethodInUse):
		httpx.Error(w, http.StatusConflict, CodeLoginMethodInUse, "this login already belongs to another account")
	case errors.Is(err, errProviderDown):
		s.logger.ErrorContext(r.Context(), "sign-in provider failed", "error", err)
		httpx.Error(w, http.StatusServiceUnavailable, CodeProviderUnavailable, "the sign-in provider is not answering; try again")
	default:
		s.logger.ErrorContext(r.Context(), "request failed", "path", r.URL.Path, "error", err)
		httpx.Error(w, http.StatusInternalServerError, httpx.CodeInternal, "internal error")
	}
}
