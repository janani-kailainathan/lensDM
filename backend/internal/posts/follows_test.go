package posts_test

import (
	"slices"
	"strings"
	"testing"

	"lensdm/internal/httpx"
	"lensdm/internal/posts"
)

func TestFollowLists(t *testing.T) {
	e := newEnv(t)
	me, a, b, blocked, paused := e.person(t, "viewer"), e.person(t, "asha"), e.person(t, "bimal"), e.person(t, "blocked"), e.person(t, "paused")
	names := map[string]string{me.id: "viewer", a.id: "asha", b.id: "bimal", blocked.id: "blocked", paused.id: "paused"}
	page := func(who person, path string) posts.FollowList {
		t.Helper()
		var l posts.FollowList
		e.ok(t, who, "GET", path, nil, &l)
		return l
	}
	want := func(who person, path string, people ...string) {
		t.Helper()
		got := []string{}
		for _, p := range page(who, path).People {
			got = append(got, names[p.ID])
		}
		if !slices.Equal(got, people) {
			t.Errorf("%s = %v, want %v", path, got, people)
		}
	}
	if l := page(me, "/followers"); l.People == nil || len(l.People) != 0 || l.NextCursor != nil {
		t.Fatalf("at first: %+v", l)
	}

	follow := func(from, to person, age string) {
		t.Helper()
		e.exec(t, `INSERT INTO follows (follower_profile_id, followed_profile_id, created_at) VALUES ($1, $2, NOW() - $3::interval)`, from.id, to.id, age)
	}
	follow(a, me, "3 hours")
	follow(b, me, "2 hours")
	follow(blocked, me, "1 hour")
	follow(paused, me, "1 hour")
	follow(me, b, "1 day")
	follow(a, b, "1 day") // not about me
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, blocked.id, me.id)
	e.exec(t, `UPDATE profiles SET status = 'paused' WHERE id = $1`, paused.id)

	want(me, "/followers", "bimal", "asha") // the latest first, without those I can't see
	want(me, "/following", "bimal")
	want(a, "/following", "viewer", "bimal") // everyone gets their own
	want(a, "/followers")
	if l := page(me, "/followers").People; !l[0].Followed || l[1].Followed {
		t.Errorf("follow back is wrong: %+v", l)
	}

	first := page(me, "/followers?limit=1")
	if len(first.People) != 1 || first.NextCursor == nil {
		t.Fatalf("first page = %+v", first)
	}
	want(me, "/followers?limit=1&cursor="+*first.NextCursor, "asha")

	var handle string
	if err := e.pool.QueryRow(ctx, `UPDATE profiles SET handle = 'star.lens', first_name = 'Asha' WHERE id = $1 RETURNING handle`, a.id).Scan(&handle); err != nil {
		t.Fatal(err)
	}
	want(me, "/followers?q=ASH", "asha")
	want(me, "/followers?q=@star", "asha")
	want(me, "/followers?q=%40star.lens", "asha")
	want(me, "/followers?q=lens")
	want(me, "/following?q=star")
	e.wantErr(t, me, "GET", "/followers?q="+strings.Repeat("a", 51), nil, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, me, "GET", "/following?limit=51", nil, 400, httpx.CodeInvalidRequest)
	e.wantErr(t, me, "GET", "/following?cursor=x", nil, 400, httpx.CodeInvalidRequest)
}
