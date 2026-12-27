// Package website is the public website for people without the app: reporting a
// fake profile, deleting an account, and links shared from the app. It works without JavaScript and runs on
// its own port.
package website

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"embed"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"html/template"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/httprate"

	"lensdm/internal/auth"
	"lensdm/internal/connections"
	"lensdm/internal/httpx"
	"lensdm/internal/plans"
	"lensdm/internal/secret"
)

//go:embed pages
var files embed.FS

const (
	reportsPerHour = 10 // per address; phones on one mobile network share some
	postsPerMinute = 30
	signInTime     = 10 * time.Minute // to finish at Apple or Google
	confirmTime    = 15 * time.Minute // to confirm the deletion

	signInCookie   = "__Host-lensdm_signin"
	confirmPurpose = "website_delete_account"
)

// Config sets up the website.
type Config struct {
	URL            string // public address, such as https://lensdm.com
	ClientIPHeader string
	Legal          Legal
}

// Legal fills in the privacy policy and the terms.
type Legal struct {
	Name, Address, Email string // of the person or company that runs lensDM
	Place                string // where the data is stored
	Date                 string // since when both are in force
}

type legalPage struct {
	Legal
	Draft bool // something is missing
}

func (l Legal) page() legalPage {
	p := legalPage{Legal: l}
	for _, f := range []struct {
		value *string
		empty string
	}{{&p.Name, "[name]"}, {&p.Address, "[address]"}, {&p.Email, "[email]"}, {&p.Place, "[country]"}, {&p.Date, "[date]"}} {
		if *f.value == "" {
			*f.value, p.Draft = f.empty, true
		}
	}
	return p
}

// Deps are the parts of the app the pages use.
type Deps struct {
	Logger  *slog.Logger
	Auth    *auth.Service
	Reports *connections.Service
	Plans   *plans.Service
	Box     *secret.Box
}

type server struct {
	Deps
	cfg   Config
	pages map[string]*template.Template
}

type page struct {
	Title string
	Error string
	Data  any
}

// New returns the website.
func New(d Deps, cfg Config) (http.Handler, error) {
	s := &server{Deps: d, cfg: cfg, pages: map[string]*template.Template{}}
	for _, name := range []string{"home", "report", "delete", "confirm", "message", "privacy", "terms", "shared"} {
		t, err := template.ParseFS(files, "pages/layout.html", "pages/"+name+".html")
		if err != nil {
			return nil, err
		}
		s.pages[name] = t
	}
	// Other websites may not submit our forms. Apple and Google must, at the end
	// of a sign-in; the cookie and state protect that one.
	forms := http.NewCrossOriginProtection()
	forms.AddInsecureBypassPattern("POST /delete-account/callback/{provider}")
	limit := func(n int, window time.Duration) func(http.Handler) http.Handler {
		return httprate.Limit(n, window,
			httprate.WithKeyFuncs(func(r *http.Request) (string, error) { return httpx.ClientIP(r, cfg.ClientIPHeader), nil }),
			httprate.WithLimitHandler(func(w http.ResponseWriter, _ *http.Request) {
				s.message(w, http.StatusTooManyRequests, "Too many attempts", "Please wait a while and try again.")
			}))
	}

	r := chi.NewRouter()
	r.Use(headers, forms.Handler)
	r.NotFound(func(w http.ResponseWriter, _ *http.Request) {
		s.message(w, http.StatusNotFound, "Page not found", "Check the address, or go back to the start page.")
	})
	r.Get("/style.css", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "public, max-age=3600")
		http.ServeFileFS(w, r, files, "pages/style.css")
	})
	r.Get("/", func(w http.ResponseWriter, _ *http.Request) {
		s.render(w, http.StatusOK, "home", page{Title: "lensDM"})
	})
	for path, title := range map[string]string{"privacy": "Privacy policy", "terms": "Terms of use"} {
		p := page{Title: title, Data: cfg.Legal.page()}
		r.Get("/"+path, func(w http.ResponseWriter, _ *http.Request) { s.render(w, http.StatusOK, path, p) })
	}
	// Links that people share from the app. The page is the same whoever it is
	// about, and whether or not they exist: nobody's profile is on the open web.
	for kind, title := range map[string]string{"u": "Someone shared a profile with you", "p": "Someone shared a post with you"} {
		r.Get("/"+kind+"/{id}", func(w http.ResponseWriter, r *http.Request) {
			id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
			if !ok {
				s.message(w, http.StatusNotFound, "Page not found", "Check the address, or go back to the start page.")
				return
			}
			w.Header().Set("X-Robots-Tag", "noindex")
			s.render(w, http.StatusOK, "shared", page{Title: title, Data: map[string]string{"Kind": kind, "ID": id}})
		})
	}
	r.Get("/report", func(w http.ResponseWriter, r *http.Request) {
		s.reportForm(w, http.StatusOK, connections.PublicReport{Handle: r.URL.Query().Get("handle")}, "")
	})
	r.With(limit(reportsPerHour, time.Hour)).Post("/report", s.report)
	r.Get("/delete-account", func(w http.ResponseWriter, _ *http.Request) {
		s.render(w, http.StatusOK, "delete", page{Title: "Delete your account", Data: s.Auth.WebProviders()})
	})
	r.Get("/delete-account/{provider}", s.signIn)
	r.Group(func(g chi.Router) {
		g.Use(limit(postsPerMinute, time.Minute))
		g.Post("/delete-account/callback/{provider}", s.signedIn)
		g.Post("/delete-account", s.delete)
	})
	return r, nil
}

func headers(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", "default-src 'none'; style-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
		h.Set("Cache-Control", "no-store")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Content-Type-Options", "nosniff")
		r.Body = http.MaxBytesReader(w, r.Body, httpx.MaxJSONBody)
		next.ServeHTTP(w, r)
	})
}

func (s *server) render(w http.ResponseWriter, status int, name string, p page) {
	var b bytes.Buffer
	if err := s.pages[name].ExecuteTemplate(&b, "layout.html", p); err != nil {
		s.Logger.Error("website page", "name", name, "error", err)
		http.Error(w, "Something went wrong.", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	_, _ = b.WriteTo(w)
}

func (s *server) message(w http.ResponseWriter, status int, title, text string) {
	s.render(w, status, "message", page{Title: title, Data: text})
}

func (s *server) broken(w http.ResponseWriter, r *http.Request, err error) {
	s.Logger.ErrorContext(r.Context(), "website request failed", "path", r.URL.Path, "error", err)
	s.message(w, http.StatusInternalServerError, "Something went wrong", "This is our fault. Please try again in a few minutes.")
}

// --- Reporting a profile ----------------------------------------------------

type choice struct{ Value, Label string }

var reasons = []choice{
	{"impersonation", "It pretends to be me or someone I know"},
	{"underage", "The person is under 18"},
	{"scam", "It asks for money or is a scam"},
	{"harassment", "Harassment or threats"},
	{"inappropriate", "Inappropriate photos or text"},
	{"other", "Something else"},
}

func (s *server) reportForm(w http.ResponseWriter, status int, in connections.PublicReport, problem string) {
	s.render(w, status, "report", page{Title: "Report a profile", Error: problem, Data: map[string]any{"In": in, "Reasons": reasons}})
}

func (s *server) report(w http.ResponseWriter, r *http.Request) {
	const thanks = "Thank you. A person will look at the profile. We may write to your email address if we need to know more."
	in := connections.PublicReport{
		Handle: r.PostFormValue("handle"), Reason: r.PostFormValue("reason"), Details: r.PostFormValue("details"), Email: r.PostFormValue("email"),
	}
	if r.PostFormValue("website") != "" { // people do not see this field, but robots fill it in
		s.message(w, http.StatusOK, "Report received", thanks)
		return
	}
	err := s.Reports.ReportPublicly(r.Context(), in)
	var problem connections.Problem
	switch {
	case errors.As(err, &problem):
		s.reportForm(w, http.StatusUnprocessableEntity, in, problem.Error())
	case err != nil:
		s.broken(w, r, err)
	default:
		s.message(w, http.StatusOK, "Report received", thanks)
	}
}

// --- Deleting an account ----------------------------------------------------

func provider(r *http.Request) auth.Provider { return auth.Provider(chi.URLParam(r, "provider")) }

func (s *server) callback(p auth.Provider) string {
	return s.cfg.URL + "/delete-account/callback/" + string(p)
}

// state ties the answer from Apple or Google to the browser that asked. nonce,
// which never leaves the cookie, does the same for the token.
func state(nonce string) string {
	sum := sha256.Sum256([]byte("state " + nonce))
	return hex.EncodeToString(sum[:])
}

func (s *server) signIn(w http.ResponseWriter, r *http.Request) {
	raw := make([]byte, 32)
	_, _ = rand.Read(raw) // never fails: see crypto/rand
	nonce := base64.RawURLEncoding.EncodeToString(raw)
	link, ok := s.Auth.WebSignInURL(provider(r), s.callback(provider(r)), state(nonce), nonce)
	if !ok {
		s.message(w, http.StatusNotFound, "Page not found", "This way of signing in is not available.")
		return
	}
	setCookie(w, nonce, int(signInTime.Seconds()))
	http.Redirect(w, r, link, http.StatusSeeOther)
}

// setCookie must allow requests from other sites, because the answer is posted
// by Apple's or Google's page.
func setCookie(w http.ResponseWriter, value string, maxAge int) {
	http.SetCookie(w, &http.Cookie{Name: signInCookie, Value: value, Path: "/", MaxAge: maxAge, Secure: true, HttpOnly: true, SameSite: http.SameSiteNoneMode})
}

// permission lets its holder delete one account for a short time.
type permission struct {
	AccountID string    `json:"account_id"`
	Expires   time.Time `json:"expires"`
}

func (s *server) signedIn(w http.ResponseWriter, r *http.Request) {
	again := func() {
		s.message(w, http.StatusBadRequest, "Sign-in did not work", "It was cancelled, took too long, or your browser blocked cookies. Go back to “Delete your account” and try again. Nothing was deleted.")
	}
	cookie, err := r.Cookie(signInCookie)
	setCookie(w, "", -1)
	if err != nil || cookie.Value == "" || subtle.ConstantTimeCompare([]byte(r.PostFormValue("state")), []byte(state(cookie.Value))) != 1 || r.PostFormValue("id_token") == "" {
		again()
		return
	}
	id, err := s.Auth.WebAccount(r.Context(), provider(r), r.PostFormValue("id_token"), cookie.Value)
	switch {
	case errors.Is(err, auth.ErrNoWebAccount):
		s.message(w, http.StatusNotFound, "No account found", "This login has no lensDM account. If you sign in to the app another way, try that one. Nothing was deleted.")
		return
	case errors.Is(err, auth.ErrWebSignIn):
		s.Logger.WarnContext(r.Context(), "website sign-in refused", "error", err)
		again()
		return
	case err != nil:
		s.broken(w, r, err)
		return
	}
	s.confirm(w, r, id, http.StatusOK, "")
}

func (s *server) confirm(w http.ResponseWriter, r *http.Request, accountID string, status int, problem string) {
	raw, err := json.Marshal(permission{accountID, time.Now().Add(confirmTime)})
	if err != nil {
		s.broken(w, r, err)
		return
	}
	plan, err := s.Plans.Plan(r.Context(), accountID)
	if err != nil {
		s.broken(w, r, err)
		return
	}
	s.render(w, status, "confirm", page{Title: "Delete your account?", Error: problem, Data: map[string]any{
		"Permission": base64.RawURLEncoding.EncodeToString(s.Box.Seal(raw, confirmPurpose)),
		"Apple":      plan.Source != nil && *plan.Source == "apple" && plan.Renews,
	}})
}

func (s *server) delete(w http.ResponseWriter, r *http.Request) {
	id, ok := s.permitted(r.PostFormValue("permission"))
	if !ok {
		s.message(w, http.StatusBadRequest, "Please sign in again", "For your safety, this page only works for a few minutes. Nothing was deleted.")
		return
	}
	if r.PostFormValue("sure") != "yes" {
		s.confirm(w, r, id, http.StatusUnprocessableEntity, "Tick the box to confirm.")
		return
	}
	if err := s.Auth.DeleteAccount(r.Context(), id); err != nil {
		s.broken(w, r, err)
		return
	}
	s.message(w, http.StatusOK, "Your account is deleted", "Your profile, photos, matches and messages are gone. Stored files are erased within a few hours.")
}

func (s *server) permitted(sealed string) (accountID string, ok bool) {
	raw, err := base64.RawURLEncoding.DecodeString(strings.TrimSpace(sealed))
	if err != nil {
		return "", false
	}
	plain, err := s.Box.Open(raw, confirmPurpose)
	if err != nil {
		return "", false
	}
	var p permission
	if json.Unmarshal(plain, &p) != nil || time.Now().After(p.Expires) {
		return "", false
	}
	return p.AccountID, true
}
