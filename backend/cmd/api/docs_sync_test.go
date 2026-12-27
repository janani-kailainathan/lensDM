package main

import (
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

	apispec "lensdm/docs"
	"lensdm/internal/astrology"
	"lensdm/internal/astrology/numerology"
	"lensdm/internal/astrology/vedic"
	"lensdm/internal/astrology/western"
	"lensdm/internal/auth"
	"lensdm/internal/chat"
	"lensdm/internal/connections"
	"lensdm/internal/export"
	"lensdm/internal/httpx"
	"lensdm/internal/live"
	"lensdm/internal/matching"
	"lensdm/internal/plans"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
	"lensdm/internal/push"
	"lensdm/internal/storage"
	"lensdm/internal/verification"
)

// These tests keep docs/openapi.yaml in lock-step with the code. When one fails, update the spec (or the code) so they agree again.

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
	router := newRouter(routerDeps{logger: slog.New(slog.DiscardHandler), auth: &auth.Service{}, uploads: &storage.Uploads{}, profiles: &profile.Service{}, verify: &verification.Service{}, posts: &posts.Service{}, connections: &connections.Service{}, chat: &chat.Service{}, live: &live.Hub{}, push: &push.Service{}, plans: &plans.Service{}, export: &export.Service{}})

	var code []string
	err := chi.Walk(router.(chi.Routes), func(method, route string, _ http.Handler, _ ...func(http.Handler) http.Handler) error {
		// Only the public API surface is documented (dev docs routes are not).
		if strings.HasPrefix(route, "/v1/") || route == "/healthz" {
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
	cases := []struct {
		schema string
		value  any
	}{
		{"Health", healthResponse{}},
		{"Error", httpx.ErrorBody{}},
		{"ErrorDetail", httpx.ErrorDetail{}},
		{"Credentials", auth.Credentials{}},
		{"SignInResponse", auth.SignInResponse{}},
		{"Account", auth.Account{}},
		{"LoginMethod", auth.LoginMethod{}},
		{"UploadRequest", storage.UploadRequest{}},
		{"Upload", storage.Upload{}},
		{"ProfileInput", profile.Input{}},
		{"MyProfile", profile.Mine{}},
		{"Profile", profile.Public{}},
		{"Photo", profile.Photo{}},
		{"PhotosResponse", profile.PhotosResponse{}},
		{"AddPhotoRequest", profile.AddPhotoRequest{}},
		{"OrderPhotosRequest", profile.OrderPhotosRequest{}},
		{"PartnerPreferences", profile.Preferences{}},
		{"Dealbreakers", matching.Dealbreakers{}},
		{"Settings", profile.Settings{}},
		{"BirthInput", profile.Birth{}},
		{"Horoscope", profile.Horoscope{}},
		{"VerificationInput", verification.Input{}},
		{"VerificationStatus", verification.Status{}},
		{"VerificationRequest", verification.Request{}},
		{"VerificationCode", verification.Code{}},
		{"ProfileStats", profile.Stats{}},
		{"PostInput", posts.Input{}},
		{"PostInputPhoto", posts.InputPhoto{}},
		{"Post", posts.Post{}},
		{"PostAuthor", posts.Author{}},
		{"PostPhoto", posts.Photo{}},
		{"PostList", posts.List{}},
		{"ReactionRequest", posts.ReactionRequest{}},
		{"Reactions", posts.Reactions{}},
		{"Following", posts.Following{}},
		{"TheirHoroscope", profile.TheirHoroscope{}},
		{"Card", profile.Card{}},
		{"MatchReport", matching.MatchReport{}},
		{"MatchFactor", matching.Factor{}},
		{"EngineResult", matching.EngineResult{}},
		{"VedicMatchDetails", matching.VedicDetails{}},
		{"VedicSummary", matching.VedicSummary{}},
		{"PoruthamReport", vedic.PoruthamReport{}},
		{"Porutham", vedic.Porutham{}},
		{"SynastryReport", western.SynastryReport{}},
		{"InterAspect", western.InterAspect{}},
		{"NumerologyMatchDetails", matching.NumerologyDetails{}},
		{"SendInterest", connections.SendRequest{}},
		{"Interest", connections.Interest{}},
		{"InterestList", connections.InterestList{}},
		{"Match", connections.Match{}},
		{"MatchList", connections.MatchList{}},
		{"Blocked", connections.Blocked{}},
		{"BlockList", connections.BlockList{}},
		{"MyReport", connections.MyReport{}},
		{"MyReportList", connections.MyReportList{}},
		{"ReportInput", connections.ReportInput{}},
		{"Message", chat.Message{}},
		{"MessageList", chat.MessageList{}},
		{"Conversation", chat.Conversation{}},
		{"ConversationList", chat.ConversationList{}},
		{"MessageInput", chat.SendInput{}},
		{"ReadRequest", chat.ReadRequest{}},
		{"Device", push.Device{}},
		{"LiveEvent", live.Event{}},
		{"LiveInput", live.Incoming{}},
		{"LikeEvent", chat.LikeEvent{}},
		{"ReadEvent", chat.ReadEvent{}},
		{"TypingEvent", chat.TypingEvent{}},
		{"InterestEvent", connections.InterestEvent{}},
		{"MatchEvent", connections.MatchEvent{}},
		{"Plan", plans.Plan{}},
		{"ApplePurchase", plans.ApplePurchase{}},
		{"Charts", astrology.Charts{}},
		{"ResolvedBirth", astrology.ResolvedBirth{}},
		{"VedicChart", vedic.Chart{}},
		{"VedicPosition", vedic.Position{}},
		{"Dosha", vedic.Dosha{}},
		{"PapaEntry", vedic.PapaEntry{}},
		{"WesternChart", western.Chart{}},
		{"WesternPlacement", western.Placement{}},
		{"NumerologyProfile", numerology.Profile{}},
		{"NumerologyNumbers", numerology.Numbers{}},
	}
	for _, tc := range cases {
		t.Run(tc.schema, func(t *testing.T) {
			props := dig(t, openapi, "components", "schemas", tc.schema, "properties")
			var documented []string
			for name := range props {
				documented = append(documented, name)
			}
			sort.Strings(documented)
			actual := jsonFields(reflect.TypeOf(tc.value))
			if !slices.Equal(documented, actual) {
				t.Errorf("schema %s has fields %v but Go type %T encodes %v",
					tc.schema, documented, tc.value, actual)
			}
		})
	}
}

func TestSpecRefsResolve(t *testing.T) {
	for _, name := range []string{"openapi.yaml"} {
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
