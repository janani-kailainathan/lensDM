package posts_test

import (
	"testing"
	"time"

	"lensdm/internal/httpx"
	"lensdm/internal/posts"
)

func TestActivity(t *testing.T) {
	e := newEnv(t)
	me, a, b, blocked := e.person(t, "viewer"), e.person(t, "asha"), e.person(t, "bimal"), e.person(t, "blocked")
	list := func(query string) posts.ActivityList {
		t.Helper()
		var l posts.ActivityList
		e.ok(t, me, "GET", "/activity"+query, nil, &l)
		return l
	}
	if l := list(""); l.Activity == nil || len(l.Activity) != 0 || l.New != 0 {
		t.Fatalf("at first: %+v", l)
	}

	post, other := e.post(t, me).ID, e.post(t, a).ID
	at := func(age string, sql string, args ...any) {
		t.Helper()
		e.exec(t, `UPDATE profiles SET activity_seen_at = NOW() - INTERVAL '1 day' WHERE id = $1`, me.id)
		e.exec(t, sql, append(args, age)...)
	}
	const like = `INSERT INTO likes (post_id, profile_id, reaction, created_at) VALUES ($1, $2, $3, NOW() - $4::interval)`
	const follow = `INSERT INTO follows (follower_profile_id, followed_profile_id, created_at) VALUES ($1, $2, NOW() - $3::interval)`
	at("2 days", follow, a.id, me.id)
	at("3 hours", like, post, a.id, "wow")
	at("2 hours", like, post, b.id, "clap")
	at("1 hour", like, post, me.id, "love")      // my own
	at("1 hour", like, post, blocked.id, "love") // blocked me
	at("1 hour", like, other, b.id, "love")      // not my post
	at("1 hour", follow, b.id, me.id)
	at("1 minute", follow, blocked.id, me.id)
	at("1 minute", follow, me.id, b.id)
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, blocked.id, me.id)

	l := list("")
	if len(l.Activity) != 3 || l.New != 2 || l.NextCursor != nil {
		t.Fatalf("got %d, %d new", len(l.Activity), l.New)
	}
	x, y, z := l.Activity[0], l.Activity[1], l.Activity[2]
	if x.Type != "follow" || x.Person.ID != b.id || !x.Person.Followed || x.Post != nil || !x.New {
		t.Errorf("first = %+v", x)
	}
	if y.Type != "reaction" || y.Person.ID != b.id || y.Others != 1 || *y.Reaction != "clap" || y.Post.ID != post || y.Post.PhotoURL == "" || !y.New {
		t.Errorf("second = %+v", y)
	}
	if z.Type != "follow" || z.Person.ID != a.id || z.Person.Followed || z.New {
		t.Errorf("third = %+v", z)
	}

	one := list("?limit=2")
	if two := list("?limit=2&cursor=" + *one.NextCursor); len(two.Activity) != 1 || two.Activity[0].Person.ID != a.id || two.NextCursor != nil {
		t.Errorf("second page = %+v", two.Activity)
	}

	// Seeing the older one leaves the newer one new, and looking again at old
	// ones or a wrong clock changes nothing.
	e.ok(t, me, "PUT", "/activity/seen", posts.SeenRequest{Until: y.CreatedAt}, nil)
	if n := list("").New; n != 1 {
		t.Errorf("%d new after seeing one", n)
	}
	e.ok(t, me, "PUT", "/activity/seen", posts.SeenRequest{Until: time.Now().Add(-72 * time.Hour)}, nil)
	if n := list("").New; n != 1 {
		t.Errorf("%d new after an older time", n)
	}
	e.ok(t, me, "PUT", "/activity/seen", posts.SeenRequest{Until: time.Now().Add(72 * time.Hour)}, nil)
	if n := list("").New; n != 0 {
		t.Errorf("%d new after seeing all", n)
	}
	e.ok(t, a, "PUT", "/posts/"+post+"/reaction", posts.ReactionRequest{Reaction: "love"}, nil) // a change, not a new one
	if n := list("").New; n != 0 {
		t.Errorf("%d new after a changed reaction", n)
	}
	e.wantErr(t, me, "GET", "/activity?limit=51", nil, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, me, "PUT", "/activity/seen", map[string]string{"until": "x"}, 400, httpx.CodeInvalidRequest)
}
