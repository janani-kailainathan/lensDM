package matching

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"reflect"
	"testing"

	"github.com/google/uuid"

	"lensdm/internal/astrology"
	"lensdm/internal/database"
)

// TestPGStoreIntegration exercises the real tables. Set TEST_DATABASE_URL.
func TestPGStoreIntegration(t *testing.T) {
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := database.NewPool(ctx, dsn, 4)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if err := database.Migrate(ctx, pool); err != nil {
		t.Fatal(err)
	}
	store := NewPGStore(pool, quiet)

	newUser := func() string {
		var id string
		err := pool.QueryRow(ctx, `INSERT INTO users (username) VALUES ($1) RETURNING id::text`, "m_"+uuid.NewString()[:8]).Scan(&id)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1::uuid`, id) })
		return id
	}
	bride, groom := newUser(), newUser()

	// Unknown user → ErrNotFound; invalid input → ErrInvalidBirth.
	if _, err := store.SaveBirthDetails(ctx, uuid.NewString(), Female, birth("1994-03-12", "06:40")); !errors.Is(err, ErrNotFound) {
		t.Errorf("unknown user err = %v", err)
	}
	bad := birth("1994-03-12", "06:40")
	bad.Timezone = "Mars/Olympus"
	if _, err := store.SaveBirthDetails(ctx, bride, Female, bad); !errors.Is(err, astrology.ErrInvalidBirth) {
		t.Errorf("bad timezone err = %v", err)
	}

	saved, err := store.SaveBirthDetails(ctx, bride, Female, birth("1994-03-12", "06:40"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.SaveBirthDetails(ctx, groom, Male, birth("1990-11-02", "21:15")); err != nil {
		t.Fatal(err)
	}

	// Round trip, including the indexed filter columns.
	got, err := store.BirthProfiles(ctx, bride)
	if err != nil {
		t.Fatal(err)
	}
	p := got[bride]
	if p.BirthDetails != saved.BirthDetails || p.Charts.VedicVakya.Nakshatra != saved.Charts.VedicVakya.Nakshatra ||
		!p.ComputedAt.Equal(saved.ComputedAt) || p.Charts.Birth.UTC != saved.Charts.Birth.UTC {
		t.Errorf("round trip mismatch:\n got %+v\nwant %+v", p.BirthDetails, saved.BirthDetails)
	}
	var vakNak, lifePath int
	var vakDosha bool
	if err := pool.QueryRow(ctx, `SELECT vakya_nakshatra, vakya_dosha, life_path FROM birth_profiles WHERE user_id = $1`, bride).Scan(&vakNak, &vakDosha, &lifePath); err != nil {
		t.Fatal(err)
	}
	if vakNak != saved.Charts.VedicVakya.Nakshatra || vakDosha != saved.Charts.VedicVakya.Dosha.HasDosha || lifePath != saved.Charts.Numerology.Pythagorean.LifePath {
		t.Error("filter columns do not match the charts")
	}

	// Stale chart versions are recomputed on load and written back.
	if _, err := pool.Exec(ctx, `UPDATE birth_profiles SET chart_versions = '{"vakya":"old"}' WHERE user_id = $1`, bride); err != nil {
		t.Fatal(err)
	}
	got, err = store.BirthProfiles(ctx, bride)
	if err != nil {
		t.Fatal(err)
	}
	current, _ := astrology.CurrentVersions()
	if got[bride].ChartVersions != current || !got[bride].ComputedAt.After(saved.ComputedAt) {
		t.Errorf("stale charts not recomputed: %+v", got[bride].ChartVersions)
	}

	// Preferences: defaults, save, unknown user.
	prefs, err := store.Preferences(ctx, bride)
	if err != nil || prefs.UpdatedAt != nil || len(prefs.PreferredEngines) != 0 {
		t.Fatalf("default prefs = %+v, %v", prefs, err)
	}
	if _, err := store.SavePreferences(ctx, Preferences{UserID: bride, PreferredEngines: []EngineID{EngineVedicThirukanitham}, Dealbreakers: Dealbreakers{RequireRajjuMatch: true, MinPoruthams: 4}, NumerologySystem: "CHALDEAN"}); err != nil {
		t.Fatal(err)
	}
	if _, err := store.SavePreferences(ctx, Preferences{UserID: uuid.NewString(), NumerologySystem: "PYTHAGOREAN"}); !errors.Is(err, ErrNotFound) {
		t.Errorf("unknown user prefs err = %v", err)
	}

	// End to end through the orchestrator: evaluate, then served from cache.
	o := NewOrchestrator(registry(t), store, quiet)
	r1, err := o.EvaluateMatchRequest(ctx, bride, groom, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(r1.Results) != 1 || r1.Results[0].Engine != EngineVedicThirukanitham || r1.Cached {
		t.Fatalf("report = %+v", r1)
	}
	r2, err := o.EvaluateMatchRequest(ctx, bride, groom, nil)
	if err != nil || !r2.Cached || r2.ID != r1.ID || !sameJSON(r2.Results[0].Details, r1.Results[0].Details) {
		t.Errorf("second evaluation should be the cached report (cached=%v err=%v)", r2.Cached, err)
	}
	// Updating birth details changes the key, so a fresh report is made.
	if _, err := store.SaveBirthDetails(ctx, groom, Male, birth("1990-11-02", "21:45")); err != nil {
		t.Fatal(err)
	}
	r3, err := o.EvaluateMatchRequest(ctx, bride, groom, nil)
	if err != nil || r3.Cached || r3.ID == r1.ID {
		t.Errorf("report after birth update: cached=%v sameID=%v err=%v", r3.Cached, r3.ID == r1.ID, err)
	}
	var rows int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM match_requests WHERE requester_id = $1`, bride).Scan(&rows)
	if rows != 2 {
		t.Errorf("match_requests rows = %d, want 2", rows)
	}
}

// sameJSON compares JSON semantically (JSONB does not preserve key order).
func sameJSON(a, b []byte) bool {
	var x, y any
	return json.Unmarshal(a, &x) == nil && json.Unmarshal(b, &y) == nil && reflect.DeepEqual(x, y)
}
