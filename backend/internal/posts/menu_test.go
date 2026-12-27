package posts_test

import (
	"slices"
	"testing"

	"lensdm/internal/httpx"
	"lensdm/internal/posts"
	"lensdm/internal/profile"
)

func TestSaveAndMute(t *testing.T) {
	e := newEnv(t)
	me, a, b := e.person(t, "viewer"), e.person(t, "asha"), e.person(t, "bimal")
	one := e.write(t, a, "first", "3 hours")
	two := e.write(t, b, "second", "2 hours")
	hidden := e.write(t, b, "hidden", "1 hour")
	e.exec(t, `UPDATE posts SET hidden_at = NOW() WHERE id = $1`, hidden)
	list := func(path string) (ids []string) {
		t.Helper()
		var l posts.List
		e.ok(t, me, "GET", path, nil, &l)
		for _, p := range l.Posts {
			ids = append(ids, p.ID)
		}
		return ids
	}
	same := func(path string, want ...string) {
		t.Helper()
		if got := list(path); !slices.Equal(got, want) {
			t.Errorf("%s = %v, want %v", path, got, want)
		}
	}
	const nobody = "0b1a7c3e-1111-4222-8333-444455556666"

	same("/saved")
	for _, id := range []string{two, one, two} { // saving again keeps its place
		e.ok(t, me, "PUT", "/posts/"+id+"/save", nil, nil)
	}
	same("/saved", one, two)
	var p posts.Post
	e.ok(t, me, "GET", "/posts/"+one, nil, &p)
	if !p.Saved || p.ReactionCount != 0 {
		t.Errorf("post = %+v", p)
	}
	e.ok(t, b, "GET", "/posts/"+one, nil, &p)
	if p.Saved {
		t.Error("someone else sees that it is saved")
	}
	e.wantErr(t, me, "PUT", "/posts/"+hidden+"/save", nil, 404, httpx.CodeNotFound)
	e.wantErr(t, me, "PUT", "/posts/"+nobody+"/save", nil, 404, httpx.CodeNotFound)
	e.ok(t, me, "DELETE", "/posts/"+two+"/save", nil, nil)
	same("/saved", one)

	muted := func() bool {
		t.Helper()
		var p profile.Public
		e.ok(t, me, "GET", "/profiles/"+a.id, nil, &p)
		return p.Muted
	}
	same("/feed", two, one)
	e.ok(t, me, "PUT", "/profiles/"+a.id+"/mute", nil, nil)
	e.ok(t, me, "PUT", "/profiles/"+a.id+"/mute", nil, nil)
	same("/feed", two)
	var d posts.Discover
	e.ok(t, me, "GET", "/discover", nil, &d)
	if len(d.Popular) != 1 || d.Popular[0].ID != two {
		t.Errorf("popular = %+v", d.Popular)
	}
	// Only there; whoever looks for the person still finds everything.
	same("/profiles/"+a.id+"/posts", one)
	same("/saved", one)
	same("/posts?q=first", one)
	if !muted() {
		t.Error("the profile doesn't say so")
	}
	e.ok(t, me, "DELETE", "/profiles/"+a.id+"/mute", nil, nil)
	same("/feed", two, one)
	if muted() {
		t.Error("still muted")
	}
	e.wantErr(t, me, "PUT", "/profiles/"+me.id+"/mute", nil, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, me, "PUT", "/profiles/"+nobody+"/mute", nil, 404, httpx.CodeNotFound)
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, a.id, me.id)
	e.wantErr(t, me, "PUT", "/profiles/"+a.id+"/mute", nil, 404, httpx.CodeNotFound)
	same("/saved")
}

func TestHiddenWords(t *testing.T) {
	e := newEnv(t)
	me, a := e.person(t, "viewer"), e.person(t, "asha")
	plain := e.write(t, a, "a day at the lake", "4 hours")
	e.write(t, a, "Win MONEY fast", "3 hours")
	e.write(t, a, "இலவச பரிசு", "2 hours")
	mine := e.write(t, me, "my money", "1 hour")
	e.ok(t, me, "PUT", "/me/settings", profile.Settings{Language: "en", VisibleTo: "everyone", HiddenWords: []string{" Money ", "பரிசு", "money", ""}}, nil)
	var s profile.Settings
	e.ok(t, me, "GET", "/me/settings", nil, &s)
	if !slices.Equal(s.HiddenWords, []string{"money", "பரிசு"}) {
		t.Errorf("words = %q", s.HiddenWords)
	}
	var l posts.List
	e.ok(t, me, "GET", "/feed", nil, &l)
	if len(l.Posts) != 2 || l.Posts[0].ID != mine || l.Posts[1].ID != plain {
		t.Errorf("feed = %+v", l.Posts)
	}
	var d posts.Discover
	e.ok(t, me, "GET", "/discover", nil, &d)
	if len(d.Popular) != 1 || d.Popular[0].ID != plain {
		t.Errorf("popular = %+v", d.Popular)
	}
	e.ok(t, a, "GET", "/feed", nil, &l)
	if len(l.Posts) != 4 {
		t.Errorf("someone else sees %d posts", len(l.Posts))
	}
}
