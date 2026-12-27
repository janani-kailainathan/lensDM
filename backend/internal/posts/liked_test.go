package posts_test

import (
	"slices"
	"testing"

	"lensdm/internal/posts"
)

func TestLiked(t *testing.T) {
	e := newEnv(t)
	me, a, b := e.person(t, "viewer"), e.person(t, "asha"), e.person(t, "bimal")
	old := e.write(t, a, "written first", "3 days")
	newer := e.write(t, a, "written later", "1 day")
	e.write(t, a, "not liked", "1 hour")
	hidden := e.write(t, a, "hidden later", "1 hour")
	gone := e.write(t, b, "blocks me later", "1 hour")
	liked := func(query string) (ids []string, next *string) {
		t.Helper()
		var l posts.List
		e.ok(t, me, "GET", "/likes"+query, nil, &l)
		for _, p := range l.Posts {
			if p.MyReaction == nil {
				t.Errorf("%q has no reaction", p.Caption)
			}
			ids = append(ids, p.ID)
		}
		return ids, l.NextCursor
	}
	if got, _ := liked(""); got != nil {
		t.Errorf("before any like: %v", got)
	}
	for _, id := range []string{newer, gone, old, hidden} {
		e.ok(t, me, "PUT", "/posts/"+id+"/reaction", map[string]any{"reaction": "wow"}, nil)
	}
	e.ok(t, b, "PUT", "/posts/"+old+"/reaction", map[string]any{"reaction": "love"}, nil)
	if got, _ := liked(""); !slices.Equal(got, []string{hidden, old, gone, newer}) {
		t.Errorf("liked = %v", got)
	}
	e.exec(t, `UPDATE posts SET hidden_at = NOW() WHERE id = $1`, hidden)
	e.exec(t, `INSERT INTO blocks (blocker_profile_id, blocked_profile_id) VALUES ($1, $2)`, b.id, me.id)
	// Another reaction to the same post keeps its place.
	e.ok(t, me, "PUT", "/posts/"+newer+"/reaction", map[string]any{"reaction": "aww"}, nil)
	first, next := liked("?limit=1")
	if !slices.Equal(first, []string{old}) || next == nil {
		t.Fatalf("first page = %v, %v", first, next)
	}
	if second, next := liked("?limit=1&cursor=" + *next); !slices.Equal(second, []string{newer}) || next != nil {
		t.Errorf("second page = %v, %v", second, next)
	}
	e.ok(t, me, "DELETE", "/posts/"+old+"/reaction", nil, nil)
	if got, _ := liked(""); !slices.Equal(got, []string{newer}) {
		t.Errorf("after taking one back: %v", got)
	}
}
