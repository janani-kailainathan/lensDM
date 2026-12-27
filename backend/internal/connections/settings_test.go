package connections_test

import (
	"testing"

	"lensdm/internal/connections"
	"lensdm/internal/profile"
)

func TestOnlyPeopleWhoFitMayAsk(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	set := func(p person, from string) {
		t.Helper()
		e.ok(t, p, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone", ContactFrom: from}, nil)
	}
	set(b, "fits")
	e.exec(t, `UPDATE partner_preferences SET min_age = 98, max_age = 99 WHERE profile_id = $1`, b.id)
	e.wantErr(t, a, "POST", "/interests", connections.SendRequest{ProfileID: b.id}, 409, connections.CodeInterestOnlyFits)
	e.exec(t, `UPDATE partner_preferences SET min_age = 18, max_age = 99, communities = '{}' WHERE profile_id = $1`, b.id)
	e.send(t, a, b)
	// b can still ask or answer anyone.
	e.ok(t, b, "POST", "/interests/"+e.received(t, b)[0].ID+"/accept", nil, nil)
	e.wantErr(t, b, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone", ContactFrom: "nobody"}, 400, "invalid_request")
	e.wantErr(t, b, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone", TimeZone: "Mars/Olympus"}, 400, "invalid_request")
}

func TestMyReports(t *testing.T) {
	e := newEnv(t)
	a, b := e.pair(t)
	list := func(p person) []connections.MyReport {
		t.Helper()
		var l connections.MyReportList
		e.ok(t, p, "GET", "/me/reports", nil, &l)
		if l.Reports == nil {
			t.Error("null instead of an empty list")
		}
		return l.Reports
	}
	if len(list(a)) != 0 {
		t.Error("reports before the first one")
	}
	e.ok(t, a, "POST", "/reports", connections.ReportInput{ProfileID: b.id, Reason: "scam", Details: "asks for money"}, nil)
	e.ok(t, a, "PUT", "/profiles/"+b.id+"/block", nil, nil) // stays on the list
	got := list(a)
	if len(got) != 1 || got[0].About != "profile" || got[0].Reason != "scam" || got[0].Status != "open" || got[0].FirstName == "" {
		t.Errorf("reports = %+v", got)
	}
	if len(list(b)) != 0 {
		t.Error("the other person can see it")
	}
}
