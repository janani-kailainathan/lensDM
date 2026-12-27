package posts_test

import (
	"fmt"
	"net/url"
	"slices"
	"strings"
	"testing"

	"lensdm/internal/httpx"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
)

func (e *env) write(t *testing.T, p person, caption, age string) string {
	t.Helper()
	var id string
	if err := e.pool.QueryRow(ctx, `INSERT INTO posts (profile_id, caption, created_at) VALUES ($1, $2, NOW() - $3::interval) RETURNING id::text`,
		p.id, caption, age).Scan(&id); err != nil {
		t.Fatal(err)
	}
	e.exec(t, `INSERT INTO post_media (post_id, position, object_key, width, height) VALUES ($1::uuid, 0, $1::text, 3, 4)`, id)
	return id
}

func TestDiscoverAndSearch(t *testing.T) {
	e := newEnv(t)
	me, a, b, blocked := e.person(t, "viewer"), e.person(t, "asha"), e.person(t, "bimal"), e.person(t, "blocked")
	e.ok(t, blocked, "PUT", "/me/settings", map[string]any{"language": "en", "visible_to": "everyone"}, nil)
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, blocked.id, me.id)

	old := e.write(t, a, "long ago #old", "40 days")
	kandy := e.write(t, a, "Lake at #Kandy, #திருமணம்! 100% real", "3 hours")
	spam := e.write(t, a, "#spam #spam #spam #kandy", "2 hours")
	trip := e.write(t, b, "Trip to Kandy #kandyan #kandy", "1 hour")
	hidden := e.write(t, b, "#hidden rude", "1 hour")
	e.exec(t, `UPDATE posts SET hidden_at = NOW() WHERE id = $1`, hidden)
	secret := e.write(t, blocked, "#blocked Kandy", "1 minute")
	mine := e.write(t, me, "my own #mine", "1 minute")
	e.exec(t, `INSERT INTO likes (post_id, profile_id) VALUES ($1, $2), ($1, $3)`, kandy, me.id, b.id)
	e.exec(t, `INSERT INTO likes (post_id, profile_id, created_at) VALUES ($1, $2, NOW() - INTERVAL '8 days')`, spam, b.id)

	var d posts.Discover
	e.ok(t, me, "GET", "/discover", nil, &d)
	if d.Tags[0] != "kandy" || !slices.Contains(d.Tags, "திருமணம்") {
		t.Errorf("tags = %q", d.Tags)
	}
	for _, tag := range []string{"old", "hidden", "blocked"} {
		if slices.Contains(d.Tags, tag) {
			t.Errorf("tags have %q", tag)
		}
	}
	ids := func(list []posts.Post) (out []string) {
		for _, p := range list {
			out = append(out, p.ID)
		}
		return out
	}
	if got, want := ids(d.Popular), []string{kandy, trip, spam}; !slices.Equal(got, want) {
		t.Errorf("popular = %v, want %v", got, want)
	}

	for q, want := range map[string][]string{
		"kandy": {trip, spam, kandy}, "#KANDY": {trip, spam, kandy}, "#kandyan": {trip}, "#kand": nil, "#திருமணம்": {kandy},
		"100%": {kandy}, "%": {kandy}, "_": nil, "Asha": {spam, kandy, old}, "@asha": {spam, kandy, old}, "@asha.lens": {spam, kandy, old}, "rude": nil, "my own": {mine}, "#": nil,
	} {
		var l posts.List
		e.ok(t, me, "GET", "/posts?q="+url.QueryEscape(q), nil, &l)
		if got := ids(l.Posts); !slices.Equal(got, want) {
			t.Errorf("%q found %v, want %v (kandy %s trip %s spam %s secret %s)", q, got, want, kandy, trip, spam, secret)
		}
	}
	var one posts.List
	e.ok(t, me, "GET", "/posts?q=kandy&limit=2", nil, &one)
	e.ok(t, me, "GET", "/posts?q=kandy&limit=2&cursor="+*one.NextCursor, nil, &one)
	if got := ids(one.Posts); !slices.Equal(got, []string{kandy}) || one.NextCursor != nil {
		t.Errorf("second page = %v", got)
	}
	for _, q := range []string{"", " ", "\x00", strings.Repeat("a", 51)} {
		e.wantErr(t, me, "GET", "/posts?q="+url.QueryEscape(q), nil, 400, httpx.CodeInvalidRequest)
	}
}

func TestPeople(t *testing.T) {
	e := newEnv(t)
	me := e.person(t, "viewer")
	man := func(name, first, city, community, born string) person {
		p := e.person(t, name)
		e.ok(t, p, "PUT", "/me/profile", profile.Input{Handle: name + ".lens", FirstName: first, LastName: "Hidden", DateOfBirth: born, Gender: "male", City: city, Community: community}, nil)
		return p
	}
	names := func(query string) (out []string) {
		t.Helper()
		var l profile.PeopleList
		e.ok(t, me, "GET", "/people?"+query, nil, &l)
		if l.People == nil {
			t.Error("people is null")
		}
		for _, p := range l.People {
			if p.LastName != nil {
				t.Errorf("last name of %s before a match", p.Handle)
			}
			out = append(out, strings.TrimSuffix(p.Handle, ".lens"))
		}
		return out
	}
	check := func(query string, want ...string) {
		t.Helper()
		if got := names(query); !slices.Equal(got, want) {
			t.Errorf("?%s = %v, want %v", query, got, want)
		}
	}
	check("")
	man("nuwan", "Nuwan", "Kandy", "Tamil Hindu", "1996-01-01")
	man("sunil", "Sunil", " kandy ", "Sinhala Buddhist", "1990-01-01")
	gone, declined := man("gone", "Nuwan", "Galle", "", "1996-01-01"), man("declined", "Nuwanka", "Matara", "", "1996-01-01")
	man("kasun", "Kasun", "Galle", "Tamil Hindu", "2000-01-01")
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, gone.id, me.id)
	e.exec(t, `INSERT INTO interests (from_profile_id, to_profile_id, status) VALUES ($1, $2, 'declined')`, declined.id, me.id)

	check("", "kasun", "sunil", "nuwan")
	check("city=KANDY", "sunil", "nuwan")
	check("city=Kandy&community=tamil+hindu", "nuwan")
	check("min_age=18&max_age=27", "kasun")
	check("min_age=35", "sunil")
	check("q=NUWAN", "nuwan", "declined")
	check("q=@kas", "kasun")
	check("q=kasun.lens", "kasun")
	check("q=kasun.le", "kasun")
	check("q=lens")   // the ending of everyone
	check("q=hidden") // a last name
	check("q=%25")
	check("q=viewer")
	e.person(t, "nuwani") // women are found too
	check("q=nuwan", "nuwan", "nuwani", "declined")

	var l profile.PeopleList
	e.ok(t, me, "GET", "/people?limit=2", nil, &l)
	if len(l.People) != 2 || l.NextCursor == nil {
		t.Fatalf("first page: %d people", len(l.People))
	}
	check(fmt.Sprintf("limit=2&cursor=%s", *l.NextCursor), "nuwan")

	var d posts.Discover
	e.ok(t, me, "GET", "/discover", nil, &d)
	if !slices.Contains(d.Cities, "Galle") || len(d.Cities) != 3 { // Kandy once; Matara's man still fits
		t.Errorf("cities = %q", d.Cities)
	}
	for _, bad := range []string{"min_age=17", "max_age=x", "limit=51", "cursor=x", "q=" + strings.Repeat("a", 51)} {
		e.wantErr(t, me, "GET", "/people?"+bad, nil, 400, httpx.CodeInvalidRequest)
	}
}
