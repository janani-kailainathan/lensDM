package ephem

import (
	"sync"
	"testing"
	"time"

	"lensdm/internal/astrology/sky"
)

// ΔT in 1992 was ~59 s; Meeus' examples are given in dynamical time (TD),
// so subtract it to get the UT instant.
const deltaT1992 = 59 * time.Second

func TestMeeusReferencePositions(t *testing.T) {
	cases := []struct {
		name       string
		td         time.Time
		body       Body
		lon, lat   float64
		tolArcmins float64
	}{
		// Meeus example 47.a: apparent λ = 133.167265°, β = −3.229126°
		{"Moon 1992-04-12", time.Date(1992, 4, 12, 0, 0, 0, 0, time.UTC), Moon, 133.167265, -3.229126, 1},
		// Meeus example 33.a: apparent λ = 313.08102°, β = −2.08474°
		{"Venus 1992-12-20", time.Date(1992, 12, 20, 0, 0, 0, 0, time.UTC), Venus, 313.08102, -2.08474, 1},
	}
	for _, tc := range cases {
		p, err := Compute(tc.td.Add(-deltaT1992))
		if err != nil {
			t.Fatal(err)
		}
		if d := sky.Separation(p.Longitude[tc.body], tc.lon) * 60; d > tc.tolArcmins {
			t.Errorf("%s longitude %.6f, want %.6f (off %.2f′)", tc.name, p.Longitude[tc.body], tc.lon, d)
		}
		if d := (p.Latitude[tc.body] - tc.lat) * 60; d > tc.tolArcmins || d < -tc.tolArcmins {
			t.Errorf("%s latitude %.6f, want %.6f", tc.name, p.Latitude[tc.body], tc.lat)
		}
	}
}

func TestSiderealTimeMatchesPureGo(t *testing.T) {
	at := time.Date(2024, 3, 1, 6, 30, 0, 0, time.UTC)
	p, err := Compute(at)
	if err != nil {
		t.Fatal(err)
	}
	if d := sky.Separation(p.GAST, sky.GAST(p.JD)) * 3600; d > 1 {
		t.Errorf("GAST differs from sky.GAST by %.2f″", d)
	}
}

// Run with -race: hammers the C library from many goroutines and checks
// every result equals the single-threaded one (the mutex must serialise the
// global Pluto cache and ΔT state).
func TestConcurrentComputeIsSafe(t *testing.T) {
	instants := make([]time.Time, 40)
	want := make([]Positions, len(instants))
	base := time.Date(1950, 1, 1, 0, 0, 0, 0, time.UTC)
	for i := range instants {
		instants[i] = base.Add(time.Duration(i) * 400 * 24 * time.Hour)
		var err error
		if want[i], err = Compute(instants[i]); err != nil {
			t.Fatal(err)
		}
	}
	var wg sync.WaitGroup
	errs := make(chan string, 64)
	for g := range 32 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for k := range 50 {
				i := (g*7 + k) % len(instants)
				got, err := Compute(instants[i])
				if err != nil {
					errs <- err.Error()
					return
				}
				if got != want[i] {
					errs <- "result differs under concurrency at " + instants[i].String()
					return
				}
			}
		}()
	}
	wg.Wait()
	close(errs)
	for e := range errs {
		t.Error(e)
	}
}

func BenchmarkCompute(b *testing.B) {
	at := time.Date(1990, 6, 15, 4, 20, 0, 0, time.UTC)
	for b.Loop() {
		if _, err := Compute(at); err != nil {
			b.Fatal(err)
		}
	}
}
