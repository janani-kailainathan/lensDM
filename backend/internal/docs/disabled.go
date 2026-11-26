//go:build !devdocs

package docs

import (
	"log/slog"

	"github.com/go-chi/chi/v5"
)

// Enabled reports whether this binary serves the API docs.
const Enabled = false

// RegisterRoutes is a no-op in builds without the devdocs tag.
func RegisterRoutes(chi.Router, *slog.Logger) {}
