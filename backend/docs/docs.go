// Package docs embeds the API specifications (openapi.yaml, asyncapi.yaml).
//
// Only the dev-only docs server (internal/docs, built with -tags devdocs) and
// tests import it, so production binaries do not contain these files.
package docs

import "embed"

// Specs holds openapi.yaml and asyncapi.yaml.
//
//go:embed openapi.yaml asyncapi.yaml
var Specs embed.FS
