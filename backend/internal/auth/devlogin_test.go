//go:build devlogin

package auth

import (
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestDevLogin(t *testing.T) {
	e := newEnv(t)
	signIn := func(name string) (int, SignInResponse) {
		rec := httptest.NewRecorder()
		e.router.ServeHTTP(rec, httptest.NewRequest("POST", "/auth/dev", strings.NewReader(`{"name":"`+name+`"}`)))
		var out SignInResponse
		_ = json.Unmarshal(rec.Body.Bytes(), &out)
		return rec.Code, out
	}
	_, first := signIn("Amaya")
	code, again := signIn(" amaya ")
	_, other := signIn("ruwan")
	if code != 200 || !first.NewAccount || again.NewAccount || first.Account.ID != again.Account.ID || other.Account.ID == first.Account.ID || first.Token == again.Token {
		t.Errorf("first %+v\nagain %+v\nother %+v", first, again, other)
	}
	if code, _ := signIn(" "); code != 400 {
		t.Errorf("an empty name signed in: %d", code)
	}
}
