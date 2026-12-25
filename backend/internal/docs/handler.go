//go:build devdocs

package docs

import (
	"embed"
	"io/fs"
	"log/slog"
	"net/http"

	"github.com/go-chi/chi/v5"

	specs "lensdm/docs"
)

// Enabled reports whether this binary serves the API docs.
const Enabled = true

//go:embed assets
var assets embed.FS

// RegisterRoutes mounts the docs pages, the raw specs and their static assets.
func RegisterRoutes(r chi.Router, logger *slog.Logger) {
	r.Get("/openapi.yaml", serveSpec("openapi.yaml"))

	r.Get("/docs", servePage("assets/docs.html"))
	r.Handle("/docs/assets/*", http.StripPrefix("/docs/", noStore(http.FileServerFS(assets))))

	logger.Info("dev API docs enabled", "path", "/docs")
}

func serveSpec(name string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		data, err := fs.ReadFile(specs.Specs, name)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		specHeaders(w, "application/yaml; charset=utf-8")
		_, _ = w.Write(data)
	}
}

func specHeaders(w http.ResponseWriter, contentType string) {
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Access-Control-Allow-Origin", "*")
	w.Header().Set("Cache-Control", "no-store")
}

func servePage(path string) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		data, err := fs.ReadFile(assets, path)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		// Lock the pages to this server: no CDN, fonts, telemetry or proxy
		// can be contacted even if a vendored script tries to.
		w.Header().Set("Content-Security-Policy",
			"default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "+
				"img-src 'self' data: blob:; font-src 'self' data:; "+
				"connect-src 'self'; "+
				"frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		_, _ = w.Write(data)
	}
}

func noStore(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		next.ServeHTTP(w, r)
	})
}
