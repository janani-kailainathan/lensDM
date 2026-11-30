//go:build devdocs

package docs

import (
	"bytes"
	"embed"
	"encoding/json"
	"fmt"
	"io/fs"
	"log/slog"
	"net/http"

	"github.com/go-chi/chi/v5"
	"go.yaml.in/yaml/v3"

	specs "lensdm/docs"
)

// Enabled reports whether this binary serves the API docs.
const Enabled = true

//go:embed assets
var assets embed.FS

// RegisterRoutes mounts the docs pages, the raw specs and their static assets.
func RegisterRoutes(r chi.Router, logger *slog.Logger) {
	asyncJSON, err := yamlToJSON("asyncapi.yaml")
	if err != nil {
		logger.Error("docs: asyncapi.yaml is not valid YAML; /asyncapi.json will fail", "error", err)
	}

	r.Get("/openapi.yaml", serveSpec("openapi.yaml"))
	r.Get("/asyncapi.yaml", serveSpec("asyncapi.yaml"))
	r.Get("/asyncapi.json", func(w http.ResponseWriter, _ *http.Request) {
		if err != nil {
			http.Error(w, "asyncapi.yaml failed to parse: "+err.Error(), http.StatusInternalServerError)
			return
		}
		specHeaders(w, "application/json; charset=utf-8")
		_, _ = w.Write(asyncJSON)
	})

	r.Get("/docs", servePage("assets/docs.html"))
	r.Get("/ws-docs", servePage("assets/ws-docs.html"))
	r.Handle("/docs/assets/*", http.StripPrefix("/docs/", noStore(http.FileServerFS(assets))))

	logger.Info("dev API docs enabled", "rest", "/docs", "websocket", "/ws-docs")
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
	return func(w http.ResponseWriter, r *http.Request) {
		data, err := fs.ReadFile(assets, path)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		// Lock the pages to this server: no CDN, fonts, telemetry or proxy
		// can be contacted even if a vendored script tries to.
		w.Header().Set("Content-Security-Policy", fmt.Sprintf(
			"default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "+
				"img-src 'self' data: blob:; font-src 'self' data:; "+
				"connect-src 'self' ws://%[1]s wss://%[1]s; "+
				"frame-ancestors 'none'; base-uri 'none'; form-action 'none'", r.Host))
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

// yamlToJSON converts a spec to JSON, keeping mapping keys in their YAML
// order so the playground lists packets and example fields as written.
func yamlToJSON(name string) ([]byte, error) {
	raw, err := fs.ReadFile(specs.Specs, name)
	if err != nil {
		return nil, err
	}
	var root yaml.Node
	if err := yaml.Unmarshal(raw, &root); err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	if err := writeJSON(&buf, &root); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func writeJSON(buf *bytes.Buffer, n *yaml.Node) error {
	switch n.Kind {
	case yaml.DocumentNode:
		if len(n.Content) == 0 {
			buf.WriteString("null")
			return nil
		}
		return writeJSON(buf, n.Content[0])
	case yaml.AliasNode:
		return writeJSON(buf, n.Alias)
	case yaml.MappingNode:
		buf.WriteByte('{')
		for i := 0; i+1 < len(n.Content); i += 2 {
			if i > 0 {
				buf.WriteByte(',')
			}
			key, err := json.Marshal(n.Content[i].Value)
			if err != nil {
				return err
			}
			buf.Write(key)
			buf.WriteByte(':')
			if err := writeJSON(buf, n.Content[i+1]); err != nil {
				return err
			}
		}
		buf.WriteByte('}')
	case yaml.SequenceNode:
		buf.WriteByte('[')
		for i, c := range n.Content {
			if i > 0 {
				buf.WriteByte(',')
			}
			if err := writeJSON(buf, c); err != nil {
				return err
			}
		}
		buf.WriteByte(']')
	case yaml.ScalarNode:
		var v any
		if err := n.Decode(&v); err != nil {
			return err
		}
		b, err := json.Marshal(v)
		if err != nil {
			return fmt.Errorf("line %d: %w", n.Line, err)
		}
		buf.Write(b)
	default:
		return fmt.Errorf("line %d: unsupported YAML node kind %d", n.Line, n.Kind)
	}
	return nil
}
