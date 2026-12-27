// Package admin is the private website for reviewing people. It runs on its own
// port, never on the public API.
package admin

import (
	"bytes"
	"context"
	"embed"
	"errors"
	"fmt"
	"html/template"
	"log/slog"
	"net"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"lensdm/internal/auth"
	"lensdm/internal/connections"
	"lensdm/internal/httpx"
	"lensdm/internal/plans"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/storage"
	"lensdm/internal/verification"
)

//go:embed pages
var files embed.FS

// Config sets who may enter. Sign-in happens at Cloudflare Access, which sends
// a signed token with every request; we check it again here.
type Config struct {
	AccessURL      string // https://<team>.cloudflareaccess.com; empty only in dev
	AccessAudience string
	Emails         []string
}

// Deps are the parts of the app the pages use.
type Deps struct {
	Pool     *pgxpool.Pool
	Logger   *slog.Logger
	R2       *storage.R2
	Auth     *auth.Service
	Profiles *profile.Service
	Verify   *verification.Service
	Posts    *posts.Service
	Reports  *connections.Service
	Plans    *plans.Service
}

type server struct {
	Deps
	cfg      Config
	verifier *oidc.IDTokenVerifier
	pages    map[string]*template.Template
	csp      string
}

// New returns the admin website. Without an AccessURL there is no sign-in, and
// it only answers this computer.
func New(d Deps, cfg Config) (http.Handler, error) {
	s := &server{Deps: d, cfg: cfg, pages: map[string]*template.Template{}}
	if cfg.AccessURL != "" {
		if cfg.AccessAudience == "" || len(cfg.Emails) == 0 {
			return nil, errors.New("admin: an audience and at least one email are required")
		}
		keys := oidc.NewRemoteKeySet(context.Background(), cfg.AccessURL+"/cdn-cgi/access/certs")
		s.verifier = oidc.NewVerifier(cfg.AccessURL, keys, &oidc.Config{ClientID: cfg.AccessAudience})
	}
	origins, err := d.R2.Origins()
	if err != nil {
		return nil, err
	}
	sources := "'self' " + strings.Join(origins, " ")
	s.csp = "default-src 'none'; style-src 'self'; img-src " + sources + "; media-src " + sources +
		"; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
	for _, name := range []string{"queue", "request", "photos", "posts", "reports", "accounts", "account", "message"} {
		if s.pages[name], err = template.New("layout.html").Funcs(funcs).ParseFS(files, "pages/layout.html", "pages/"+name+".html"); err != nil {
			return nil, err
		}
	}

	r := chi.NewRouter()
	// Stops other websites from submitting our forms through the admin's browser.
	r.Use(s.headers, s.requireAdmin, http.NewCrossOriginProtection().Handler)
	r.NotFound(func(w http.ResponseWriter, r *http.Request) { s.fail(w, r, errNotFound) })
	r.Get("/style.css", func(w http.ResponseWriter, r *http.Request) { http.ServeFileFS(w, r, files, "pages/style.css") })
	r.Get("/", s.queue)
	r.Get("/requests/{id}", s.request)
	r.Get("/requests/{id}/{file}", s.file)
	r.Post("/requests/{id}/approve", s.approve)
	r.Post("/requests/{id}/reject", s.reject)
	r.Get("/photos", s.photos)
	r.Post("/photos/{id}", s.reviewPhoto)
	r.Get("/reports", s.reports)
	r.Post("/reports/{id}", s.resolveReport)
	r.Get("/posts", s.posts)
	r.Post("/posts/{id}", s.reviewPost)
	r.Get("/accounts", s.accounts)
	r.Get("/accounts/{id}", s.account)
	r.Post("/accounts/{id}/status", s.setStatus)
	r.Post("/accounts/{id}/revoke", s.revoke)
	return r, nil
}

func (s *server) headers(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", s.csp)
		h.Set("Cache-Control", "no-store")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Robots-Tag", "noindex")
		r.Body = http.MaxBytesReader(w, r.Body, httpx.MaxJSONBody)
		next.ServeHTTP(w, r)
	})
}

type adminKey struct{}

func who(r *http.Request) string { return r.Context().Value(adminKey{}).(string) }

func (s *server) requireAdmin(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		email, err := s.identify(r)
		if err != nil {
			s.Logger.WarnContext(r.Context(), "admin access refused", "error", err)
			http.Error(w, "You may not open this page.", http.StatusForbidden)
			return
		}
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), adminKey{}, email)))
	})
}

func (s *server) identify(r *http.Request) (string, error) {
	if s.verifier == nil {
		return "dev", onlyThisComputer(r)
	}
	token, err := s.verifier.Verify(r.Context(), r.Header.Get("Cf-Access-Jwt-Assertion"))
	if err != nil {
		return "", err
	}
	var claims struct {
		Email string `json:"email"`
	}
	if err := token.Claims(&claims); err != nil {
		return "", err
	}
	email := strings.ToLower(claims.Email)
	if email == "" || !slices.ContainsFunc(s.cfg.Emails, func(e string) bool { return strings.EqualFold(e, email) }) {
		return "", errors.New("not on the list of admins")
	}
	return email, nil
}

// onlyThisComputer checks the address and the name used, because a website can
// point its own name at 127.0.0.1.
func onlyThisComputer(r *http.Request) error {
	peer, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return err
	}
	host := r.Host
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	if ip := net.ParseIP(peer); ip == nil || !ip.IsLoopback() || (host != "localhost" && host != "127.0.0.1") {
		return errors.New("without Cloudflare Access, only this computer may connect")
	}
	return nil
}

var (
	errNotFound = errors.New("not found")
	colombo     = time.FixedZone("Sri Lanka", 5*3600+1800)
	funcs       = template.FuncMap{
		"when": func(t time.Time) string { return t.In(colombo).Format("2 Jan 2006, 15:04") },
		"date": func(t time.Time) string { return t.Format("2 January 2006") },
		"doc": func(kind string) string {
			if kind == verification.IC {
				return "IC"
			}
			return "Passport"
		},
		"reason": func(code string) string {
			for _, r := range verification.Reasons {
				if string(r.Reason) == code {
					return r.Label
				}
			}
			return code
		},
	}
)

type page struct {
	Title, Admin, Error string
	Data                any
	Form                url.Values // what was typed, after a mistake
}

func (s *server) render(w http.ResponseWriter, r *http.Request, status int, name string, p page) {
	p.Admin = who(r)
	var buf bytes.Buffer
	if err := s.pages[name].Execute(&buf, p); err != nil {
		s.Logger.ErrorContext(r.Context(), "admin page", "page", name, "error", err)
		http.Error(w, "Something went wrong.", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	_, _ = buf.WriteTo(w)
}

func (s *server) fail(w http.ResponseWriter, r *http.Request, err error) {
	status, text := http.StatusInternalServerError, "Something went wrong. The details are in the server log."
	switch {
	case errors.Is(err, errNotFound), errors.Is(err, auth.ErrNoAccount), verification.IsNotFound(err):
		status, text = http.StatusNotFound, "Not found. The person may have deleted their account."
	case verification.IsInvalid(err), errors.Is(err, auth.ErrNoReason), errors.Is(err, auth.ErrSameStatus):
		status, text = http.StatusUnprocessableEntity, err.Error()
	default:
		s.Logger.ErrorContext(r.Context(), "admin request failed", "path", r.URL.Path, "error", err)
	}
	s.render(w, r, status, "message", page{Title: "Problem", Error: text})
}

// id reads the {id} in the address, answering 404 itself if it is not a UUID.
func (s *server) id(w http.ResponseWriter, r *http.Request) (string, bool) {
	id, ok := httpx.ParseUUID(chi.URLParam(r, "id"))
	if !ok {
		s.fail(w, r, errNotFound)
	}
	return id, ok
}

func (s *server) queue(w http.ResponseWriter, r *http.Request) {
	waiting, err := s.Verify.Queue(r.Context())
	if err != nil {
		s.fail(w, r, err)
		return
	}
	photos, err := s.Profiles.PendingPhotos(r.Context())
	if err != nil {
		s.fail(w, r, err)
		return
	}
	reports, err := s.Reports.CountOpenReports(r.Context())
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.render(w, r, http.StatusOK, "queue", page{Title: "Waiting for review", Data: map[string]any{"Requests": waiting, "Photos": len(photos), "Reports": reports}})
}

func (s *server) request(w http.ResponseWriter, r *http.Request) {
	if id, ok := s.id(w, r); ok {
		s.showRequest(w, r, id, nil)
	}
}

func (s *server) showRequest(w http.ResponseWriter, r *http.Request, id string, mistake error) {
	d, err := s.Verify.Detail(r.Context(), id)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	p := page{Title: "Verify " + d.FirstName, Data: map[string]any{"D": d, "Reasons": verification.Reasons}, Form: r.PostForm}
	status := http.StatusOK
	if mistake != nil {
		status, p.Error = http.StatusUnprocessableEntity, mistake.Error()
	}
	s.render(w, r, status, "request", p)
}

func (s *server) file(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	link, err := s.Verify.OpenFile(r.Context(), who(r), id, chi.URLParam(r, "file"))
	if err != nil {
		s.fail(w, r, err)
		return
	}
	http.Redirect(w, r, link, http.StatusFound)
}

// decided goes back to the queue, or shows the request again with the mistake.
func (s *server) decided(w http.ResponseWriter, r *http.Request, id string, err error) {
	switch {
	case err == nil:
		http.Redirect(w, r, "/", http.StatusSeeOther)
	case verification.IsInvalid(err):
		s.showRequest(w, r, id, err)
	default:
		s.fail(w, r, err)
	}
}

func (s *server) approve(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	a := verification.Approval{
		LegalName: r.PostFormValue("legal_name"), DateOfBirth: r.PostFormValue("date_of_birth"), Number: r.PostFormValue("number"),
		Seen: r.PostFormValue("seen"), Confirmed: r.PostFormValue("confirmed") != "",
	}
	for _, raw := range r.PostForm["photo"] {
		photo, ok := httpx.ParseUUID(raw)
		if !ok {
			s.fail(w, r, errNotFound)
			return
		}
		a.SeenPhotos = append(a.SeenPhotos, photo)
	}
	s.decided(w, r, id, s.Verify.Approve(r.Context(), who(r), id, a))
}

func (s *server) reject(w http.ResponseWriter, r *http.Request) {
	if id, ok := s.id(w, r); ok {
		s.decided(w, r, id, s.Verify.Reject(r.Context(), who(r), id, verification.Reason(r.PostFormValue("reason")), r.PostFormValue("note")))
	}
}

func (s *server) photos(w http.ResponseWriter, r *http.Request) {
	list, err := s.Profiles.PendingPhotos(r.Context())
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.render(w, r, http.StatusOK, "photos", page{Title: "New photos", Data: list})
}

func (s *server) reviewPhoto(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	decision := r.PostFormValue("decision")
	if decision != "approve" && decision != "remove" {
		s.fail(w, r, errNotFound)
		return
	}
	if err := s.Profiles.ReviewPhoto(r.Context(), who(r), id, decision == "approve"); err != nil {
		s.fail(w, r, err)
		return
	}
	http.Redirect(w, r, "/photos", http.StatusSeeOther)
}

// posts lists the newest posts, of everyone or of ?account=.
func (s *server) posts(w http.ResponseWriter, r *http.Request) {
	account := r.URL.Query().Get("account")
	if account != "" {
		var ok bool
		if account, ok = httpx.ParseUUID(account); !ok {
			s.fail(w, r, errNotFound)
			return
		}
	}
	list, err := s.Posts.Recent(r.Context(), account)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.render(w, r, http.StatusOK, "posts", page{Title: "Newest posts", Data: list})
}

func (s *server) reviewPost(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	decision := r.PostFormValue("decision")
	if decision != "hide" && decision != "show" {
		s.fail(w, r, errNotFound)
		return
	}
	if err := s.Posts.SetHidden(r.Context(), who(r), id, decision == "hide"); err != nil {
		s.fail(w, r, err)
		return
	}
	back := "/posts"
	if r.PostFormValue("back") == "reports" {
		back = "/reports"
	}
	http.Redirect(w, r, back, http.StatusSeeOther)
}

func (s *server) reports(w http.ResponseWriter, r *http.Request) {
	list, err := s.Reports.OpenReports(r.Context())
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.render(w, r, http.StatusOK, "reports", page{Title: "Reports", Data: list})
}

func (s *server) resolveReport(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	decision := r.PostFormValue("decision")
	if decision != "actioned" && decision != "dismissed" {
		s.fail(w, r, errNotFound)
		return
	}
	if err := s.Reports.Resolve(r.Context(), who(r), id, decision == "actioned"); err != nil {
		s.fail(w, r, err)
		return
	}
	http.Redirect(w, r, "/reports", http.StatusSeeOther)
}

type accountLine struct {
	ID, Status, FirstName, LegalName, Handle string
	Verified                                 bool
	CreatedAt                                time.Time
}

func (s *server) accounts(w http.ResponseWriter, r *http.Request) {
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	rows, err := s.Pool.Query(r.Context(), `
SELECT a.id::text, a.status, COALESCE(p.first_name, ''), COALESCE(pe.legal_name, ''), COALESCE(p.handle, ''), pe.verified_at IS NOT NULL, a.created_at
FROM accounts a JOIN people pe ON pe.id = a.person_id LEFT JOIN profiles p ON p.person_id = pe.id
WHERE $1 = '' OR a.id::text = lower($1) OR p.handle IN (lower(ltrim($1, '@')), lower(ltrim($1, '@')) || '.lens')
   OR strpos(lower(COALESCE(pe.legal_name, '')), lower($1)) > 0
   OR strpos(lower(COALESCE(p.first_name || ' ' || p.last_name, '')), lower($1)) > 0
   OR EXISTS (SELECT 1 FROM login_methods l WHERE l.account_id = a.id AND lower(l.email) = lower($1))
ORDER BY a.created_at DESC LIMIT 50`, q)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	list, err := pgx.CollectRows(rows, pgx.RowToStructByPos[accountLine])
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.render(w, r, http.StatusOK, "accounts", page{Title: "Accounts", Data: map[string]any{"Query": q, "List": list}})
}

type accountPage struct {
	accountLine
	PersonID  string
	Emails    []string
	Approved  int // documents
	Requests  []requestLine
	Log       []logLine
	TrialEnds time.Time
	Paid      []plans.Paid
}

type requestLine struct {
	ID, DocumentType, Status, Reason string
	CreatedAt                        time.Time
}

type logLine struct {
	Admin, Action, Details string
	CreatedAt              time.Time
}

func (s *server) account(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	a, err := s.loadAccount(r.Context(), id)
	if err != nil {
		s.fail(w, r, err)
		return
	}
	s.render(w, r, http.StatusOK, "account", page{Title: "Account", Data: a})
}

func (s *server) loadAccount(ctx context.Context, id string) (a accountPage, err error) {
	var profileID string
	err = s.Pool.QueryRow(ctx, `
SELECT a.id::text, a.status, COALESCE(p.first_name, ''), COALESCE(pe.legal_name, ''), COALESCE(p.handle, ''), pe.verified_at IS NOT NULL,
       a.created_at, pe.id::text, COALESCE(p.id::text, ''),
       ARRAY(SELECT type || ': ' || COALESCE(email, 'no email') FROM login_methods WHERE account_id = a.id ORDER BY created_at),
       (SELECT count(*) FROM identity_docs WHERE person_id = pe.id AND status = 'approved')
FROM accounts a JOIN people pe ON pe.id = a.person_id LEFT JOIN profiles p ON p.person_id = pe.id WHERE a.id = $1`, id).
		Scan(&a.ID, &a.Status, &a.FirstName, &a.LegalName, &a.Handle, &a.Verified, &a.CreatedAt, &a.PersonID, &profileID, &a.Emails, &a.Approved)
	if errors.Is(err, pgx.ErrNoRows) {
		return a, errNotFound
	}
	if err != nil {
		return a, err
	}
	rows, err := s.Pool.Query(ctx, `
SELECT r.id::text, d.type, r.status, COALESCE(r.decision_reason, ''), r.created_at
FROM verification_requests r JOIN identity_docs d ON d.id = r.identity_doc_id WHERE r.person_id = $1 ORDER BY r.created_at DESC LIMIT 50`, a.PersonID)
	if err != nil {
		return a, err
	}
	if a.Requests, err = pgx.CollectRows(rows, pgx.RowToStructByPos[requestLine]); err != nil {
		return a, err
	}
	rows, err = s.Pool.Query(ctx, `
SELECT admin, action, details::text, created_at FROM admin_actions
WHERE (target_type, target_id) IN (('account', $1), ('person', $2), ('profile', $3)) ORDER BY id DESC LIMIT 50`, a.ID, a.PersonID, profileID)
	if err != nil {
		return a, err
	}
	if a.Log, err = pgx.CollectRows(rows, pgx.RowToStructByPos[logLine]); err != nil {
		return a, err
	}
	a.TrialEnds, a.Paid, err = s.Plans.History(ctx, a.ID)
	return a, err
}

func (s *server) setStatus(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	status, documents := r.PostFormValue("status"), r.PostFormValue("documents")
	if !slices.Contains([]string{"active", "suspended", "banned"}, status) {
		s.fail(w, r, errNotFound)
		return
	}
	if status == "banned" && documents == "" {
		a, err := s.loadAccount(r.Context(), id)
		if err != nil {
			s.fail(w, r, err)
			return
		}
		if a.Approved > 0 {
			s.render(w, r, http.StatusUnprocessableEntity, "account", page{Title: "Account", Data: a, Error: "Choose whether to ban the ID document too."})
			return
		}
	}
	s.changed(w, r, id, s.Auth.SetStatus(r.Context(), who(r), id, status, r.PostFormValue("reason"), documents == "ban"))
}

func (s *server) revoke(w http.ResponseWriter, r *http.Request) {
	id, ok := s.id(w, r)
	if !ok {
		return
	}
	a, err := s.loadAccount(r.Context(), id)
	if err == nil {
		err = s.Verify.Revoke(r.Context(), who(r), a.PersonID, r.PostFormValue("reason"))
	}
	s.changed(w, r, id, err)
}

func (s *server) changed(w http.ResponseWriter, r *http.Request, id string, err error) {
	if err != nil {
		s.fail(w, r, err)
		return
	}
	http.Redirect(w, r, fmt.Sprintf("/accounts/%s", id), http.StatusSeeOther)
}
