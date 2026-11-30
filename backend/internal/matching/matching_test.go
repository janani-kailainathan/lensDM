package matching

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"

	"lensdm/internal/astrology"
	"lensdm/internal/astrology/numerology"
	"lensdm/internal/astrology/vedic"
)

var quiet = slog.New(slog.NewTextHandler(io.Discard, nil))

// memStore is an in-memory Store for orchestrator tests.
type memStore struct {
	mu       sync.Mutex
	profiles map[string]UserProfile
	prefs    map[string]Preferences
	reports  map[string]MatchReport
	saves    int
}

func newMemStore() *memStore {
	return &memStore{profiles: map[string]UserProfile{}, prefs: map[string]Preferences{}, reports: map[string]MatchReport{}}
}

func (m *memStore) Profiles(_ context.Context, ids ...string) (map[string]UserProfile, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := map[string]UserProfile{}
	for _, id := range ids {
		if p, ok := m.profiles[id]; ok {
			out[id] = p
		}
	}
	return out, nil
}

func (m *memStore) Preferences(_ context.Context, id string) (Preferences, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if p, ok := m.prefs[id]; ok {
		return p, nil
	}
	return Preferences{UserID: id, NumerologySystem: numerology.Pythagorean}, nil
}

func (m *memStore) CachedReport(_ context.Context, a, b, hash string) (MatchReport, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	r, ok := m.reports[a+b+hash]
	return r, ok, nil
}

func (m *memStore) SaveReport(_ context.Context, r MatchReport) (MatchReport, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := r.RequesterID + r.TargetID + r.EngineVersionsHash
	if existing, ok := m.reports[key]; ok {
		existing.Cached = true
		return existing, nil
	}
	m.saves++
	m.reports[key] = r
	return r, nil
}

func profile(t testing.TB, g Gender, b astrology.BirthDetails) UserProfile {
	t.Helper()
	c, _, err := astrology.Compute(b)
	if err != nil {
		t.Fatal(err)
	}
	return UserProfile{UserID: uuid.NewString(), Gender: g, Charts: c, UpdatedAt: time.Now()}
}

func birth(date, tm string) astrology.BirthDetails {
	return astrology.BirthDetails{FullName: "Test Person", BirthDate: date, BirthTime: tm, Timezone: "Asia/Colombo", Latitude: 6.9271, Longitude: 79.8612}
}

func registry(t testing.TB) *Registry {
	t.Helper()
	r, err := DefaultRegistry()
	if err != nil {
		t.Fatal(err)
	}
	return r
}

func TestRegistry(t *testing.T) {
	r := registry(t)
	if got := r.IDs(); len(got) != 4 {
		t.Fatalf("IDs = %v", got)
	}
	if err := r.Register(westernMatcher{}); err == nil {
		t.Error("duplicate registration must fail")
	}
	ms, err := r.Resolve([]EngineID{EngineNumerology, EngineNumerology, EngineVedicVakya})
	if err != nil || len(ms) != 2 || ms[0].ID() != EngineNumerology {
		t.Errorf("Resolve dedupe = %v, %v", ms, err)
	}
	if _, err := r.Resolve([]EngineID{"ASTRO_DICE"}); !errors.Is(err, ErrUnknownEngine) {
		t.Errorf("unknown engine err = %v", err)
	}
}

// Every built-in engine, table-driven, on fixed pairs.
func TestEngines(t *testing.T) {
	bride := profile(t, Female, birth("1994-03-12", "06:40"))
	groom := profile(t, Male, birth("1990-11-02", "21:15"))
	twin := profile(t, Male, birth("1994-03-12", "06:40")) // same stars as the bride
	sister := profile(t, Female, birth("1991-01-20", "11:00"))
	strict := MatchOptions{Dealbreakers: Dealbreakers{RequireRajjuMatch: true, RequireVedhaiMatch: true}, NumerologySystem: numerology.Chaldean}

	cases := []struct {
		name       string
		m          Matcher
		a, b       UserProfile
		opts       MatchOptions
		status     string
		maxScore   float64
		failedRule string // expected in DealbreakersFailed, if any
	}{
		{"vakya bride/groom", mustVakya(t), bride, groom, MatchOptions{}, StatusOK, 10, ""},
		{"vakya order independent", mustVakya(t), groom, bride, MatchOptions{}, StatusOK, 10, ""},
		{"vakya same star blocks rajju", mustVakya(t), bride, twin, strict, StatusOK, 10, "RAJJU"},
		{"vakya same gender", mustVakya(t), bride, sister, MatchOptions{}, StatusUnsupported, 10, ""},
		{"thiru bride/groom", thiruMatcher{}, bride, groom, MatchOptions{}, StatusOK, 10, ""},
		{"thiru same star blocks rajju", thiruMatcher{}, bride, twin, strict, StatusOK, 10, "RAJJU"},
		{"western", westernMatcher{}, bride, groom, MatchOptions{}, StatusOK, 100, ""},
		{"western same gender ok", westernMatcher{}, bride, sister, MatchOptions{}, StatusOK, 100, ""},
		{"numerology pythagorean", numerologyMatcher{}, bride, groom, MatchOptions{}, StatusOK, 100, ""},
		{"numerology chaldean", numerologyMatcher{}, bride, groom, strict, StatusOK, 100, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			res, err := tc.m.Evaluate(context.Background(), tc.a, tc.b, tc.opts)
			if err != nil {
				t.Fatal(err)
			}
			if res.Status != tc.status || res.MaxScore != tc.maxScore || res.Engine != tc.m.ID() {
				t.Fatalf("got %s %v/%v from %s", res.Status, res.Score, res.MaxScore, res.Engine)
			}
			if res.Score < 0 || res.Score > res.MaxScore {
				t.Errorf("score %v outside 0..%v", res.Score, res.MaxScore)
			}
			if tc.failedRule != "" && !slices.Contains(res.DealbreakersFailed, tc.failedRule) {
				t.Errorf("dealbreakers failed = %v, want %s", res.DealbreakersFailed, tc.failedRule)
			}
			if res.PassesDealbreakers != (len(res.DealbreakersFailed) == 0) {
				t.Error("PassesDealbreakers inconsistent")
			}
			if res.Status == StatusOK && !json.Valid(res.Details) {
				t.Error("details must be JSON")
			}
		})
	}

	// Porutham is directional (bride → groom), so swapping requester and
	// target must give the identical report.
	r1, _ := mustVakya(t).Evaluate(context.Background(), bride, groom, MatchOptions{})
	r2, _ := mustVakya(t).Evaluate(context.Background(), groom, bride, MatchOptions{})
	if string(r1.Details) != string(r2.Details) {
		t.Error("vakya result depends on who asked")
	}
	// Numerology honours the requested system.
	n, _ := numerologyMatcher{}.Evaluate(context.Background(), bride, groom, strict)
	var nd NumerologyDetails
	_ = json.Unmarshal(n.Details, &nd)
	if nd.Primary.System != numerology.Chaldean || nd.Secondary.System != numerology.Pythagorean {
		t.Errorf("numerology systems = %s/%s", nd.Primary.System, nd.Secondary.System)
	}
}

func mustVakya(t testing.TB) Matcher {
	m, err := newVakyaMatcher()
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func TestOrchestrator(t *testing.T) {
	store := newMemStore()
	o := NewOrchestrator(registry(t), store, quiet)
	ctx := context.Background()
	bride := profile(t, Female, birth("1994-03-12", "06:40"))
	twin := profile(t, Male, birth("1994-03-12", "06:40"))
	store.profiles[bride.UserID], store.profiles[twin.UserID] = bride, twin

	// No preferences: every engine runs, each in its own block.
	r, err := o.EvaluateMatchRequest(ctx, bride.UserID, twin.UserID, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(r.Results) != 4 || r.Cached || len(r.BlockedBy) != 0 {
		t.Fatalf("report = %+v", r)
	}
	// Repeat view is served from the store.
	again, err := o.EvaluateMatchRequest(ctx, bride.UserID, twin.UserID, nil)
	if err != nil || !again.Cached || again.ID != r.ID || store.saves != 1 {
		t.Errorf("repeat: cached=%v id=%v saves=%d err=%v", again.Cached, again.ID == r.ID, store.saves, err)
	}

	// Preferences: two engines plus a Rajju dealbreaker (same star → fails).
	store.prefs[bride.UserID] = Preferences{
		UserID:           bride.UserID,
		PreferredEngines: []EngineID{EngineVedicVakya, EngineNumerology},
		Dealbreakers:     Dealbreakers{RequireRajjuMatch: true},
	}
	r, err = o.EvaluateMatchRequest(ctx, bride.UserID, twin.UserID, nil)
	if err != nil {
		t.Fatal(err)
	}
	if r.Cached || len(r.Results) != 2 || r.Results[0].Engine != EngineVedicVakya || r.Results[1].Engine != EngineNumerology {
		t.Fatalf("preferred engines not honoured: %+v", r.Results)
	}
	if !slices.Equal(r.BlockedBy, []string{"VEDIC_VAKYA: RAJJU"}) {
		t.Errorf("blocked_by = %v", r.BlockedBy)
	}
	// Explicit engines override preferences.
	r, _ = o.EvaluateMatchRequest(ctx, bride.UserID, twin.UserID, []EngineID{EngineWesternSynastry})
	if len(r.Results) != 1 || r.Results[0].Engine != EngineWesternSynastry {
		t.Errorf("override engines: %+v", r.Results)
	}

	// Errors.
	if _, err := o.EvaluateMatchRequest(ctx, bride.UserID, bride.UserID, nil); !errors.Is(err, ErrInvalid) {
		t.Errorf("self match err = %v", err)
	}
	if _, err := o.EvaluateMatchRequest(ctx, bride.UserID, uuid.NewString(), nil); !errors.Is(err, ErrNoBirthDetails) {
		t.Errorf("missing target err = %v", err)
	}
	if _, err := o.EvaluateMatchRequest(ctx, bride.UserID, twin.UserID, []EngineID{"NOPE"}); !errors.Is(err, ErrUnknownEngine) {
		t.Errorf("unknown engine err = %v", err)
	}
}

type panicky struct{}

func (panicky) ID() EngineID    { return "PANICKY" }
func (panicky) Version() string { return "0" }
func (panicky) Evaluate(context.Context, UserProfile, UserProfile, MatchOptions) (EngineResult, error) {
	panic("boom")
}

type failing struct{}

func (failing) ID() EngineID    { return "FAILING" }
func (failing) Version() string { return "0" }
func (failing) Evaluate(context.Context, UserProfile, UserProfile, MatchOptions) (EngineResult, error) {
	return EngineResult{}, errors.New("nope")
}

func TestOrchestratorIsolatesEngineFailures(t *testing.T) {
	reg := registry(t)
	_ = reg.Register(panicky{})
	_ = reg.Register(failing{})
	store := newMemStore()
	a, b := profile(t, Female, birth("1994-03-12", "06:40")), profile(t, Male, birth("1990-11-02", "21:15"))
	store.profiles[a.UserID], store.profiles[b.UserID] = a, b
	r, err := NewOrchestrator(reg, store, quiet).EvaluateMatchRequest(context.Background(), a.UserID, b.UserID,
		[]EngineID{"PANICKY", EngineNumerology, "FAILING"})
	if err != nil {
		t.Fatal(err)
	}
	got := []string{r.Results[0].Status, r.Results[1].Status, r.Results[2].Status}
	if !slices.Equal(got, []string{StatusError, StatusOK, StatusError}) {
		t.Errorf("statuses = %v", got)
	}
}

// Run with -race: many concurrent match requests over shared profiles.
func TestOrchestratorConcurrent(t *testing.T) {
	store := newMemStore()
	o := NewOrchestrator(registry(t), store, quiet)
	var users []UserProfile
	for i, g := range []Gender{Female, Male, Female, Male, Other} {
		p := profile(t, g, birth(time.Date(1985+i*3, time.Month(i+2), 10+i, 0, 0, 0, 0, time.UTC).Format(time.DateOnly), "08:30"))
		store.profiles[p.UserID] = p
		users = append(users, p)
	}
	var wg sync.WaitGroup
	errs := make(chan error, 200)
	for g := range 40 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for k := range 10 {
				a, b := users[(g+k)%len(users)], users[(g+k+1)%len(users)]
				r, err := o.EvaluateMatchRequest(context.Background(), a.UserID, b.UserID, nil)
				if err != nil {
					errs <- err
					return
				}
				if len(r.Results) != 4 {
					errs <- errors.New("incomplete report")
					return
				}
			}
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		t.Error(err)
	}
	if store.saves != len(users) { // one report per ordered pair used
		t.Errorf("saves = %d, want %d (duplicates should hit the cache)", store.saves, len(users))
	}
}

// The comparison itself must stay well under a millisecond: it only
// compares pre-computed charts.
func BenchmarkEvaluateAllEngines(b *testing.B) {
	reg := registry(b)
	a, c := profile(b, Female, birth("1994-03-12", "06:40")), profile(b, Male, birth("1990-11-02", "21:15"))
	ms, _ := reg.Resolve(reg.IDs())
	o := NewOrchestrator(reg, newMemStore(), quiet)
	for b.Loop() {
		_ = o.run(context.Background(), ms, a, c, MatchOptions{})
	}
}

func TestEvaluateIsFast(t *testing.T) {
	if testing.Short() || raceEnabled {
		t.Skip("timing check skipped under -short / -race")
	}
	reg := registry(t)
	a, c := profile(t, Female, birth("1994-03-12", "06:40")), profile(t, Male, birth("1990-11-02", "21:15"))
	ms, _ := reg.Resolve(reg.IDs())
	o := NewOrchestrator(reg, newMemStore(), quiet)
	const n = 200
	start := time.Now()
	for range n {
		_ = o.run(context.Background(), ms, a, c, MatchOptions{})
	}
	if per := time.Since(start) / n; per > time.Millisecond {
		t.Errorf("evaluating all four engines takes %v, want < 1ms", per)
	}
}

func TestVedicDetailsShape(t *testing.T) {
	a, b := profile(t, Female, birth("1994-03-12", "06:40")), profile(t, Male, birth("1990-11-02", "21:15"))
	res, _ := thiruMatcher{}.Evaluate(context.Background(), a, b, MatchOptions{})
	var d VedicDetails
	if err := json.Unmarshal(res.Details, &d); err != nil {
		t.Fatal(err)
	}
	if d.BrideID != a.UserID || d.GroomID != b.UserID || len(d.Porutham.Poruthams) != 10 {
		t.Errorf("details = %+v", d)
	}
	if d.Bride.Nakshatra != a.Charts.VedicThiru.NakshatraName || !strings.Contains(d.Porutham.Poruthams[8].Name, "RAJJU") {
		t.Error("summary does not reflect the charts")
	}
}

// Meena (bride) / Karthik (groom): under Vakya the groom has an active Sevvai
// dosha and the bride's is cancelled, so the pair is Sevvai-incompatible.
func sevvaiMismatchPair(t *testing.T) (UserProfile, UserProfile) {
	t.Helper()
	bride := profile(t, Female, astrology.BirthDetails{FullName: "Meena Rajan", BirthDate: "1996-10-26", BirthTime: "00:15", Timezone: "Asia/Colombo", Latitude: 9.6615, Longitude: 80.0255})
	groom := profile(t, Male, astrology.BirthDetails{FullName: "Karthik Sundaram", BirthDate: "1993-04-18", BirthTime: "14:20", Timezone: "Asia/Kolkata", Latitude: 13.0827, Longitude: 80.2707})
	return bride, groom
}

func TestSevvaiDealbreaker(t *testing.T) {
	bride, groom := sevvaiMismatchPair(t)
	m := mustVakya(t)
	evaluate := func(require bool) (EngineResult, VedicDetails) {
		opts := DefaultMatchOptions()
		opts.RequireSevvaiCompatible = require
		res, err := m.Evaluate(context.Background(), bride, groom, opts)
		if err != nil {
			t.Fatal(err)
		}
		var d VedicDetails
		_ = json.Unmarshal(res.Details, &d)
		return res, d
	}
	res, d := evaluate(true)
	if d.Porutham.SevvaiCompatible || !d.Porutham.GroomDosha.SevvaiActive || d.Porutham.BrideDosha.SevvaiActive {
		t.Fatalf("fixture no longer a Sevvai mismatch: bride %v groom %v", d.Porutham.BrideDosha.SevvaiActive, d.Porutham.GroomDosha.SevvaiActive)
	}
	if res.Verdict != VerdictNotRecommended || !slices.Contains(res.DealbreakersFailed, "SEVVAI_DOSHA") || res.PassesDealbreakers {
		t.Errorf("required: verdict %s, failed %v", res.Verdict, res.DealbreakersFailed)
	}
	// Not required: no dealbreaker, and the verdict comes from the
	// poruthams alone (this pair: Rajju and Vedhai pass, 6.5 points).
	res, d = evaluate(false)
	if slices.Contains(res.DealbreakersFailed, "SEVVAI_DOSHA") {
		t.Errorf("not required but failed: %v", res.DealbreakersFailed)
	}
	if !d.Porutham.RajjuMatch || !d.Porutham.VedhaiMatch || d.Porutham.Points != 6.5 || res.Verdict != VerdictAcceptable {
		t.Errorf("not required: verdict %s (rajju %v vedhai %v points %v)", res.Verdict, d.Porutham.RajjuMatch, d.Porutham.VedhaiMatch, d.Porutham.Points)
	}
}

func TestSevvaiRequiredByDefault(t *testing.T) {
	if !(Dealbreakers{}).SevvaiRequired() || !*(Dealbreakers{}).WithDefaults().RequireSevvaiCompatible {
		t.Fatal("Sevvai compatibility must default to required")
	}
	store := newMemStore()
	o := NewOrchestrator(registry(t), store, quiet)
	bride, groom := sevvaiMismatchPair(t)
	store.profiles[bride.UserID], store.profiles[groom.UserID] = bride, groom
	ctx := context.Background()

	r, err := o.EvaluateMatchRequest(ctx, bride.UserID, groom.UserID, []EngineID{EngineVedicVakya})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Contains(r.BlockedBy, "VEDIC_VAKYA: SEVVAI_DOSHA") {
		t.Errorf("default blocked_by = %v", r.BlockedBy)
	}
	off := false
	store.prefs[bride.UserID] = Preferences{UserID: bride.UserID, Dealbreakers: Dealbreakers{RequireSevvaiCompatible: &off}}
	r, err = o.EvaluateMatchRequest(ctx, bride.UserID, groom.UserID, []EngineID{EngineVedicVakya})
	if err != nil {
		t.Fatal(err)
	}
	if r.Cached || slices.Contains(r.BlockedBy, "VEDIC_VAKYA: SEVVAI_DOSHA") {
		t.Errorf("opted out: cached=%v blocked_by=%v", r.Cached, r.BlockedBy)
	}
}

// Same star on the pass list: different padas are exempt from Rajju; the
// same pada asks for an astrologer instead of NOT_RECOMMENDED.
func TestEkaNakshatraVerdicts(t *testing.T) {
	withMoon := func(g Gender, moon float64) UserProfile {
		c, err := vedic.BuildChart("THIRUKANITHAM", "LAHIRI", 0, 5, map[vedic.Planet]float64{
			vedic.Sun: 100, vedic.Moon: moon, vedic.Mars: 130, vedic.Mercury: 110, vedic.Jupiter: 280,
			vedic.Venus: 200, vedic.Saturn: 300, vedic.Rahu: 70, vedic.Ketu: 250,
		})
		if err != nil {
			t.Fatal(err)
		}
		return UserProfile{UserID: uuid.NewString(), Gender: g, Charts: astrology.Charts{VedicThiru: c}}
	}
	for _, tc := range []struct {
		name         string
		bride, groom float64
		rajjuStatus  string
		verdictNot   string // verdict must not be this
		verdict      string // or must be exactly this
	}{
		{"Rohini, different padas", 41, 47, vedic.RajjuEkaException, VerdictNotRecommended, ""},
		{"Rohini, same pada", 41, 42, vedic.RajjuConsult, "", VerdictConsultAstrologer},
		{"Bharani, different padas", 14, 24, vedic.RajjuFail, "", VerdictNotRecommended},
	} {
		res, err := thiruMatcher{}.Evaluate(context.Background(), withMoon(Female, tc.bride), withMoon(Male, tc.groom),
			MatchOptions{RequireSevvaiCompatible: true, Dealbreakers: Dealbreakers{RequireRajjuMatch: true}})
		if err != nil {
			t.Fatal(err)
		}
		var d VedicDetails
		_ = json.Unmarshal(res.Details, &d)
		if d.Porutham.RajjuStatus != tc.rajjuStatus {
			t.Errorf("%s: rajju status %s, want %s", tc.name, d.Porutham.RajjuStatus, tc.rajjuStatus)
		}
		if (tc.verdict != "" && res.Verdict != tc.verdict) || (tc.verdictNot != "" && res.Verdict == tc.verdictNot) {
			t.Errorf("%s: verdict %s", tc.name, res.Verdict)
		}
		if exempt := tc.rajjuStatus == vedic.RajjuEkaException; exempt == slices.Contains(res.DealbreakersFailed, "RAJJU") {
			t.Errorf("%s: RAJJU dealbreaker = %v", tc.name, res.DealbreakersFailed)
		}
	}
}
