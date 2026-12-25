// Package docs serves local, development-only API documentation:
//
//	/docs           Scalar API reference for docs/openapi.yaml
//	/openapi.yaml   raw OpenAPI 3.1 spec
//
// It is compiled in only with the build tag `devdocs`:
//
//	go run -tags devdocs ./cmd/api
//
// Without the tag RegisterRoutes is a no-op and none of the docs assets
// (including the vendored Scalar bundle) are embedded in the binary.
// Everything is served from this process; no CDN or external host is used.
package docs
