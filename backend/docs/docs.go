// Package docs embeds the API specification (openapi.yaml).
//
// Only the dev-only docs server (internal/docs, built with -tags devdocs) and
// tests import it, so production binaries do not contain it.
package docs

import "embed"

// Specs holds openapi.yaml.
//
//go:embed openapi.yaml
var Specs embed.FS
