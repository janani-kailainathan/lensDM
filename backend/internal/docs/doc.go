// Package docs serves local, development-only API documentation:
//
//	/docs           Scalar API reference for docs/openapi.yaml
//	/ws-docs        interactive WebSocket chat playground (docs/asyncapi.yaml)
//	/openapi.yaml   raw OpenAPI 3.1 spec
//	/asyncapi.yaml  raw AsyncAPI 3.0 spec (also /asyncapi.json)
//
// It is compiled in only with the build tag `devdocs`:
//
//	go run -tags devdocs ./cmd/api
//
// Without the tag RegisterRoutes is a no-op and none of the docs assets
// (including the vendored Scalar bundle) are embedded in the binary.
// Everything is served from this process; no CDN or external host is used.
package docs
