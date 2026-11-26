package main

import (
	"io"
	"io/fs"
	"log/slog"
	"net/http"
	"reflect"
	"regexp"
	"slices"
	"sort"
	"strings"
	"testing"

	"github.com/go-chi/chi/v5"
	"go.yaml.in/yaml/v3"

	apispec "mydm/docs"
	"mydm/internal/chat"
	"mydm/internal/feed"
	"mydm/internal/storage"
)

// These tests keep docs/openapi.yaml and docs/asyncapi.yaml in lock-step with
// the code. When one fails, update the spec (or the code) so they agree again.

func loadSpec(t *testing.T, name string) map[string]any {
	t.Helper()
	raw, err := fs.ReadFile(apispec.Specs, name)
	if err != nil {
		t.Fatalf("read %s: %v", name, err)
	}
	var doc map[string]any
	if err := yaml.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("parse %s: %v", name, err)
	}
	return doc
}

// dig walks nested maps by key.
func dig(t *testing.T, node any, path ...string) map[string]any {
	t.Helper()
	for _, key := range path {
		m, ok := node.(map[string]any)
		if !ok {
			t.Fatalf("spec path %v: %q is not an object", path, key)
		}
		if node, ok = m[key]; !ok {
			t.Fatalf("spec path %v: missing %q", path, key)
		}
	}
	m, ok := node.(map[string]any)
	if !ok {
		t.Fatalf("spec path %v is not an object", path)
	}
	return m
}

var pathParam = regexp.MustCompile(`\{[^}]+\}`)

func normalize(method, path string) string {
	return strings.ToUpper(method) + " " + pathParam.ReplaceAllString(path, "{}")
}

func TestOpenAPIDocumentsEveryRoute(t *testing.T) {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	router := newRouter(routerDeps{
		logger:  logger,
		feed:    feed.NewHandler(nil, nil, logger),
		uploads: func(http.ResponseWriter, *http.Request) {},
		chat:    &chat.Handler{},
	})

	var code []string
	err := chi.Walk(router.(chi.Routes), func(method, route string, _ http.Handler, _ ...func(http.Handler) http.Handler) error {
		// Only the public API surface is documented (dev docs routes are not).
		if strings.HasPrefix(route, "/api/") || route == "/healthz" {
			code = append(code, normalize(method, route))
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}

	var documented []string
	for path, item := range dig(t, loadSpec(t, "openapi.yaml"), "paths") {
		for method := range item.(map[string]any) {
			switch method {
			case "get", "put", "post", "delete", "patch", "head", "options":
				documented = append(documented, normalize(method, path))
			}
		}
	}

	sort.Strings(code)
	sort.Strings(documented)
	for _, r := range code {
		if !slices.Contains(documented, r) {
			t.Errorf("route %s is served but missing from docs/openapi.yaml", r)
		}
	}
	for _, r := range documented {
		if !slices.Contains(code, r) {
			t.Errorf("docs/openapi.yaml documents %s, which the server does not serve", r)
		}
	}
}

func TestSpecSchemasMatchGoStructs(t *testing.T) {
	openapi := loadSpec(t, "openapi.yaml")
	asyncapi := loadSpec(t, "asyncapi.yaml")

	cases := []struct {
		spec   map[string]any
		file   string
		schema string
		value  any
	}{
		{openapi, "openapi.yaml", "Health", healthResponse{}},
		{openapi, "openapi.yaml", "ChatStorageStats", chat.WorkerStats{}},
		{openapi, "openapi.yaml", "User", feed.User{}},
		{openapi, "openapi.yaml", "CreateUserRequest", feed.CreateUserRequest{}},
		{openapi, "openapi.yaml", "PreferencesRequest", feed.PreferencesRequest{}},
		{openapi, "openapi.yaml", "UploadURLRequest", storage.UploadURLRequest{}},
		{openapi, "openapi.yaml", "UploadURL", storage.UploadURL{}},
		{openapi, "openapi.yaml", "CreatePostRequest", feed.CreatePostRequest{}},
		{openapi, "openapi.yaml", "Post", feed.Post{}},
		{openapi, "openapi.yaml", "FeedPage", feed.FeedPage{}},
		{openapi, "openapi.yaml", "ChatMessage", chat.MessageView{}},
		{openapi, "openapi.yaml", "HistoryResponse", chat.HistoryResponse{}},
		{asyncapi, "asyncapi.yaml", "InboundMessage", chat.InboundMessage{}},
		{asyncapi, "asyncapi.yaml", "OutboundFrame", chat.OutboundFrame{}},
		{asyncapi, "asyncapi.yaml", "MessageView", chat.MessageView{}},
	}
	for _, tc := range cases {
		t.Run(tc.file+"/"+tc.schema, func(t *testing.T) {
			props := dig(t, tc.spec, "components", "schemas", tc.schema, "properties")
			var documented []string
			for name := range props {
				documented = append(documented, name)
			}
			sort.Strings(documented)
			actual := jsonFields(reflect.TypeOf(tc.value))
			if !slices.Equal(documented, actual) {
				t.Errorf("%s schema %s has fields %v but Go type %T encodes %v",
					tc.file, tc.schema, documented, tc.value, actual)
			}
		})
	}
}

func TestAsyncAPIChannelIsTheServedSocket(t *testing.T) {
	address := dig(t, loadSpec(t, "asyncapi.yaml"), "channels", "chat")["address"]
	if address != "/api/v1/chat/ws" {
		t.Errorf("asyncapi channel address = %v, want /api/v1/chat/ws", address)
	}
}

func TestSpecRefsResolve(t *testing.T) {
	for _, name := range []string{"openapi.yaml", "asyncapi.yaml"} {
		doc := loadSpec(t, name)
		walk(doc, func(ref string) {
			if !strings.HasPrefix(ref, "#/") {
				t.Errorf("%s: only local $refs are supported, got %q", name, ref)
				return
			}
			var node any = doc
			for _, key := range strings.Split(strings.TrimPrefix(ref, "#/"), "/") {
				m, ok := node.(map[string]any)
				if !ok {
					node = nil
					break
				}
				node = m[key]
			}
			if node == nil {
				t.Errorf("%s: $ref %q does not resolve", name, ref)
			}
		})
	}
}

func walk(node any, visit func(ref string)) {
	switch n := node.(type) {
	case map[string]any:
		for k, v := range n {
			if s, ok := v.(string); ok && k == "$ref" {
				visit(s)
				continue
			}
			walk(v, visit)
		}
	case []any:
		for _, v := range n {
			walk(v, visit)
		}
	}
}

// jsonFields lists the JSON property names encoding/json produces for t.
func jsonFields(t reflect.Type) []string {
	var out []string
	for i := 0; i < t.NumField(); i++ {
		f := t.Field(i)
		if !f.IsExported() {
			continue
		}
		name := strings.Split(f.Tag.Get("json"), ",")[0]
		switch name {
		case "-":
			continue
		case "":
			name = f.Name
		}
		out = append(out, name)
	}
	sort.Strings(out)
	return out
}
