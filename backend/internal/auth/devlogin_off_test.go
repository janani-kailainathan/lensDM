//go:build !devlogin

package auth

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestNoDevLoginInNormalBuilds(t *testing.T) {
	e := newEnv(t)
	rec := httptest.NewRecorder()
	e.router.ServeHTTP(rec, httptest.NewRequest("POST", "/auth/dev", strings.NewReader(`{"name":"amaya"}`)))
	if DevLogin || rec.Code != 404 {
		t.Fatalf("the test login exists: %v %d", DevLogin, rec.Code)
	}
}
