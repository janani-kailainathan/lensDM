package sky

import (
	"math"
	"testing"
	"time"
)

func near(t *testing.T, name string, got, want, tol float64) {
	t.Helper()
	if d := Separation(got, want); d > tol {
		t.Errorf("%s = %.6f, want %.6f (±%g, off by %.6f)", name, got, want, tol, d)
	}
}

func TestJulianDay(t *testing.T) {
	near(t, "J2000", JulianDay(time.Date(2000, 1, 1, 12, 0, 0, 0, time.UTC)), J2000, 1e-9)
	// Meeus example 7.a: 1957 Oct 4.81 = JD 2436116.31
	got := JulianDay(time.Date(1957, 10, 4, 19, 26, 24, 0, time.UTC))
	if math.Abs(got-2436116.31) > 1e-6 {
		t.Errorf("JD = %f", got)
	}
}

func TestGMSTMeeusExample(t *testing.T) {
	// Meeus example 12.a: 1987 Apr 10 0h UT → 13h10m46.3668s = 197.693195°
	near(t, "GMST", GMST(2446895.5), 197.693195, 1e-5)
}

func TestLahiriAyanamsa(t *testing.T) {
	// Published Lahiri value for J2000: 23°51′25.5″.
	near(t, "Lahiri J2000", LahiriAyanamsa(J2000), 23+51.0/60+25.5/3600, 1.0/3600)
	// Definition epoch: 23°15′00.658″ less 16.77″ nutation.
	near(t, "Lahiri 1956", LahiriAyanamsa(2435553.5), 23.245524743, 1e-9)
}

// The Ascendant must sit on the eastern horizon: altitude 0, hour angle < 0.
// Includes polar latitudes, where the closed formula alone can return the
// western point.
func TestAscendantIsOnEasternHorizon(t *testing.T) {
	for _, lat := range []float64{-80, -69.6, -45, -10, 0, 6.93, 13.08, 28.6, 51.5, 60, 66, 67, 69.65, 75, 80} {
		for ramc := 0.0; ramc < 360; ramc += 2.5 {
			eps := 23.44
			asc := Ascendant(ramc, eps, lat)
			ra, dec := EclipticToEquatorial(asc, eps)
			h := Norm(ramc - ra)
			alt := Asin(Sin(lat)*Sin(dec) + Cos(lat)*Cos(dec)*Cos(h))
			if math.Abs(alt) > 1e-7 || Sin(h) > 0 {
				t.Fatalf("lat %v ramc %v: asc %.4f has alt %.2e, hour angle %.2f", lat, ramc, asc, alt, h)
			}
		}
	}
}

func TestPlacidusEquatorIsEqualInRA(t *testing.T) {
	// At the equator every semi-arc is 90°, so cusps are 30° apart in RA.
	eps := 23.44
	cusps, sys := Houses(100, eps, 0)
	if sys != Placidus {
		t.Fatalf("system = %s", sys)
	}
	for i := range 12 {
		ra, _ := EclipticToEquatorial(cusps[i], eps)
		// House 10 (index 9) is at RAMC; house n is at RAMC + 30·(n−10).
		want := Norm(100 + 30*float64(i-9))
		near(t, "cusp RA", ra, want, 1e-6)
	}
}

func TestPlacidusAnglesAndOrder(t *testing.T) {
	ramc, eps, lat := 250.0, 23.44, 51.5
	cusps, sys := Houses(ramc, eps, lat)
	if sys != Placidus {
		t.Fatal(sys)
	}
	near(t, "1st = ASC", cusps[0], Ascendant(ramc, eps, lat), 1e-9)
	near(t, "10th = MC", cusps[9], Midheaven(ramc, eps), 1e-9)
	// Cusps must run counter-clockwise in order.
	total := 0.0
	for i := range 12 {
		step := Norm(cusps[(i+1)%12] - cusps[i])
		if step <= 0 || step >= 180 {
			t.Fatalf("house %d spans %.3f°", i+1, step)
		}
		total += step
	}
	near(t, "sum", total, 360, 1e-6)
	if h := HouseOf(cusps[3]+0.01, cusps); h != 4 {
		t.Errorf("HouseOf just past 4th cusp = %d", h)
	}
}

func TestPolarFallsBackToPorphyry(t *testing.T) {
	_, sys := Houses(10, 23.44, 70)
	if sys != Porphyry {
		t.Errorf("lat 70 → %s, want PORPHYRY", sys)
	}
}
