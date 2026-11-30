package vakya

import (
	"fmt"
	"math"
	"os"
	"strings"
	"testing"
	"time"

	"lensdm/internal/astrology/ephem"
	"lensdm/internal/astrology/sky"
	"lensdm/internal/astrology/vedic"
)

func engine(t testing.TB) *Engine {
	t.Helper()
	e, err := Default()
	if err != nil {
		t.Fatal(err)
	}
	return e
}

func arcmin(d float64) float64 { return d / 60 }

func TestKaliEpochState(t *testing.T) {
	// Surya Siddhanta: at the Kali epoch all mean planets are at 0° Mesha,
	// the Moon's apogee at 90° and its node at 180°.
	var a Ahargana
	for name, got := range map[string]float64{
		"Sun": MeanSun(a), "Moon": MeanMoon(a), "Mars": mean(revMars, a),
		"Jupiter": mean(revJupiter, a), "Saturn": mean(revSaturn, a),
		"Mercury sighra": mean(revMercurySigh, a), "Venus sighra": mean(revVenusSighra, a),
		"ayanamsa": Ayanamsa(a),
	} {
		if sky.Separation(got, 0) > 1e-9 {
			t.Errorf("%s at epoch = %v, want 0", name, got)
		}
	}
	if MoonApogee(a) != 90 || Rahu(a) != 180 {
		t.Errorf("apogee %v node %v, want 90 180", MoonApogee(a), Rahu(a))
	}
}

// Burgess (Surya Siddhanta II, note) tabulates the apsides for Kali 3600
// (499 CE). Our values follow from the revolution numbers alone.
func TestApsidesMatchBurgess(t *testing.T) {
	a := Ahargana{Days: 3600 * civilDaysPerMahayuga / 4_320_000}
	cases := []struct {
		name string
		rev  int64
		want float64
	}{
		{"Sun", kalpaSunApogee, 77 + 14.0/60},
		{"Mars", kalpaMarsApo, 130 + 2.0/60},
		{"Mercury", kalpaMercuryApo, 220 + 26.0/60},
		{"Jupiter", kalpaJupiterApo, 171 + 16.0/60},
		{"Venus", kalpaVenusApo, 79 + 50.0/60},
		{"Saturn", kalpaSaturnApo, 236 + 37.0/60},
	}
	for _, c := range cases {
		if d := sky.Separation(apsis(c.rev, a), c.want); d > arcmin(2) {
			t.Errorf("%s apsis %.4f, Burgess %.4f (off %.1f′)", c.name, apsis(c.rev, a), c.want, d*60)
		}
	}
}

func TestAyanamsa(t *testing.T) {
	a499 := Ahargana{Days: 3600 * civilDaysPerMahayuga / 4_320_000}
	if math.Abs(Ayanamsa(a499)) > 0.01 {
		t.Errorf("ayanamsa 499 CE = %v, want 0", Ayanamsa(a499))
	}
	// 54″ a year for 1501 years.
	if got := Ayanamsa(AharganaFromJD(sky.J2000)); math.Abs(got-22.51) > 0.02 {
		t.Errorf("ayanamsa 2000 = %v, want ≈22.51", got)
	}
}

// The first two Chandravakyas ("gīr naḥ śreyaḥ" 12°03′, "dhenavaḥ śrīḥ"
// 24°09′) and the 248-day dhruva (27°44′) — our table is regenerated from
// Surya Siddhanta constants, so allow a few arcminutes.
func TestChandravakyas(t *testing.T) {
	e := engine(t)
	for _, c := range []struct {
		n    int
		want float64
	}{{1, 12 + 3.0/60}, {2, 24 + 9.0/60}, {248, 9*360 + 27 + 44.0/60}} {
		if d := math.Abs(e.Vakya(c.n) - c.want); d > arcmin(3) {
			t.Errorf("vakya %d = %.4f, traditional %.4f (off %.1f′)", c.n, e.Vakya(c.n), c.want, d*60)
		}
	}
	if math.Abs(khandaLength-248) > 0.01 {
		t.Errorf("9 anomalistic months = %v days, want ≈248", khandaLength)
	}
}

func TestChandravakyaAgreesWithSiddhantaMoon(t *testing.T) {
	// The vakya method tabulates the same manda correction; only arcminute
	// rounding and interpolation separate them.
	e := engine(t)
	for d := time.Date(1960, 1, 1, 0, 0, 0, 0, time.UTC); d.Year() < 2030; d = d.Add(97*time.Hour + 13*time.Minute) {
		a := AharganaFromJD(sky.JulianDay(d))
		moon, _, day := e.vakyaMoon(a)
		if diff := sky.Separation(moon, SiddhantaMoon(a)); diff > arcmin(1.5) {
			t.Fatalf("%s: vakya moon %.4f vs siddhanta %.4f (day %.2f)", d, moon, SiddhantaMoon(a), day)
		}
	}
}

// Tamil new year (Mesha sankranti) falls on 13 or 14 April in Vakya
// panchangams throughout the 20th and 21st centuries.
func TestMeshaSankrantiDates(t *testing.T) {
	for y := 1950; y <= 2040; y++ {
		at := sankranti(time.Date(y, 4, 8, 0, 0, 0, 0, ist))
		if at.Month() != time.April || at.Day() < 13 || at.Day() > 14 {
			t.Errorf("%d: Mesha sankranti at %s IST", y, at.Format(time.DateTime))
		}
	}
}

// sankranti finds the Sun's entry into Mesha after `from` to the minute.
func sankranti(from time.Time) time.Time {
	lo, hi := from, from.Add(15*24*time.Hour)
	for hi.Sub(lo) > time.Minute {
		mid := lo.Add(hi.Sub(lo) / 2)
		if TrueSun(AharganaFromJD(sky.JulianDay(mid))) > 180 {
			lo = mid
		} else {
			hi = mid
		}
	}
	return hi.In(ist)
}

// Regression bounds against the modern Lahiri sky (1950–2040). Surya
// Siddhanta has no evection and its planetary constants have drifted, so
// only the Sun and Moon are held tightly. Measured: Sun max 0.67°, Moon max
// 3.9° with 91.7% nakshatra agreement.
func TestAgainstModernLahiri(t *testing.T) {
	e := engine(t)
	var n, moonNak int
	var sunMax, moonMax float64
	for d := time.Date(1950, 1, 1, 6, 0, 0, 0, time.UTC); d.Year() < 2041; d = d.Add(24*time.Hour + 37*time.Minute) {
		p, err := ephem.Compute(d)
		if err != nil {
			t.Fatal(err)
		}
		dpsi, _ := sky.Nutation(p.JD)
		ay := sky.LahiriAyanamsa(p.JD)
		v := e.Longitudes(d)
		sun := sky.Norm(p.Longitude[ephem.Sun] - dpsi - ay)
		moon := sky.Norm(p.Longitude[ephem.Moon] - dpsi - ay)
		sunMax = math.Max(sunMax, sky.Separation(v[vedic.Sun], sun))
		moonMax = math.Max(moonMax, sky.Separation(v[vedic.Moon], moon))
		if vedic.Place(v[vedic.Moon]).Nakshatra == vedic.Place(moon).Nakshatra {
			moonNak++
		}
		n++
	}
	if sunMax > 1 {
		t.Errorf("Sun differs from Lahiri by up to %.2f°", sunMax)
	}
	if moonMax > 4.5 {
		t.Errorf("Moon differs from Lahiri by up to %.2f°", moonMax)
	}
	if agree := float64(moonNak) / float64(n); agree < 0.88 {
		t.Errorf("Moon nakshatra agrees with Lahiri on %.1f%% of days", 100*agree)
	}
}

func TestOverrides(t *testing.T) {
	csvText := `type,key,from,to,value,note
vakya,1,,,12:03,gir nah sreyah
shift,moon,2024-01-01,2024-01-31,+30,test
shift,LAGNA,2024-01-15,2024-01-15,-60,
`
	e, err := New(csvText, embeddedBija)
	if err != nil {
		t.Fatal(err)
	}
	if e.Vakya(1) != 12+3.0/60 {
		t.Errorf("vakya 1 = %v", e.Vakya(1))
	}
	base := engine(t)
	if e.Version() == base.Version() {
		t.Error("overrides must change the engine version")
	}
	in := time.Date(2024, 1, 10, 0, 0, 0, 0, time.UTC)
	out := time.Date(2024, 2, 10, 0, 0, 0, 0, time.UTC)
	if d := sky.Norm(e.Longitudes(in)[vedic.Moon]-base.Longitudes(in)[vedic.Moon]) - 0.5; math.Abs(d) > arcmin(1) {
		t.Errorf("moon shift inside range off by %v", d)
	}
	if d := sky.Separation(e.Longitudes(out)[vedic.Moon], base.Longitudes(out)[vedic.Moon]); d > arcmin(1) {
		t.Errorf("moon shifted outside range by %v", d)
	}
	// LAGNA shift on 15 Jan IST only: 2024-01-15 00:00 IST is 14 Jan 18:30 UTC.
	l1, _ := e.Lagna(time.Date(2024, 1, 14, 19, 0, 0, 0, time.UTC), 13, 80)
	l0, _ := base.Lagna(time.Date(2024, 1, 14, 19, 0, 0, 0, time.UTC), 13, 80)
	if math.Abs(sky.Norm(l0-l1)-1) > 1e-9 {
		t.Errorf("lagna shift = %v", sky.Norm(l0-l1))
	}

	for _, bad := range []string{
		"vakya,0,,,12:03",
		"vakya,1,,,12:75",
		"shift,PLUTO,2024-01-01,2024-01-02,1",
		"shift,MOON,2024-02-01,2024-01-01,1",
		"shift,MOON,2024-01-01,2024-01-02,abc",
		"bogus,1,,,1",
		"vakya,1",
	} {
		if _, err := New(bad, ""); err == nil {
			t.Errorf("override %q should be rejected", bad)
		}
	}
}

func TestEmbeddedOverridesParse(t *testing.T) {
	if _, err := ParseOverrides(strings.NewReader(embeddedOverrides)); err != nil {
		t.Fatal(err)
	}
}

func TestChartIsDeterministic(t *testing.T) {
	e := engine(t)
	at := time.Date(1990, 6, 15, 4, 20, 0, 0, time.UTC)
	c1, err := e.Chart(at, 9.66, 80.01) // Jaffna
	if err != nil {
		t.Fatal(err)
	}
	c2, _ := e.Chart(at, 9.66, 80.01)
	if c1.Lagna != c2.Lagna || c1.Nakshatra != c2.Nakshatra || len(c1.Grahas) != 9 {
		t.Fatalf("non-deterministic or incomplete chart: %+v", c1)
	}
	if c1.System != "VAKYA" || c1.Grahas[7].Planet != vedic.Rahu {
		t.Errorf("unexpected chart shape: %s %s", c1.System, c1.Grahas[7].Planet)
	}
	if sky.Separation(c1.Grahas[7].Longitude, c1.Grahas[8].Longitude) != 180 {
		t.Error("Ketu must be opposite Rahu")
	}
}

// TestReferenceCharts compares the engine with real Vakya charts listed in
// testdata/vakya_reference.csv. Rasi/nakshatra mismatches within the row's
// tolerance of a boundary are reported but do not fail.
func TestReferenceCharts(t *testing.T) {
	f, err := os.Open("testdata/vakya_reference.csv")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	refs, err := ParseReferenceCharts(f)
	if err != nil {
		t.Fatal(err)
	}
	if len(refs) == 0 {
		t.Skip("no reference charts yet: add 15–20 rows to testdata/vakya_reference.csv")
	}
	e := engine(t)
	total, failed := 0, 0
	for _, ref := range refs {
		for _, c := range e.Verify(ref) {
			total++
			switch {
			case c.OK:
			case c.NearBoundary:
				t.Logf("line %d %s %s %s: reference %s, engine %s (within tolerance of a boundary)", ref.Line, c.Label, c.Body, c.Field, c.Want, c.Got)
			default:
				failed++
				t.Errorf("line %d %s %s %s: reference %s, engine %s (diff %.2f°)", ref.Line, c.Label, c.Body, c.Field, c.Want, c.Got, c.DiffDeg)
			}
		}
	}
	t.Logf("%d charts, %d checks, %d failed", len(refs), total, failed)
}

func TestBijaParsing(t *testing.T) {
	b, err := ParseBija(strings.NewReader(embeddedBija))
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range []vedic.Planet{vedic.Jupiter, vedic.Saturn, vedic.Rahu, vedic.Mercury, vedic.Venus} {
		if _, ok := b[p]; !ok {
			t.Errorf("embedded bija has no %s row", p)
		}
	}
	for _, bad := range []string{"KETU,1", "PLUTO,1", "SATURN,abc", "SATURN,NaN", "SATURN,1\nSATURN,2", "SATURN"} {
		if _, err := ParseBija(strings.NewReader(bad)); err == nil {
			t.Errorf("bija %q should be rejected", bad)
		}
	}
}

func TestBijaShiftsPositions(t *testing.T) {
	base := engine(t)
	e, err := New(embeddedOverrides, "SATURN,6\nRAHU,-3")
	if err != nil {
		t.Fatal(err)
	}
	if e.Version() == base.Version() {
		t.Error("bija must change the engine version")
	}
	at := time.Date(2000, 1, 1, 0, 0, 0, 0, time.UTC)
	centuries := centuriesSinceKali(AharganaFromJD(sky.JulianDay(at)))
	got, raw := e.Longitudes(at), e.RawLongitudes(at)
	for body, slope := range map[vedic.Planet]float64{vedic.Saturn: 6, vedic.Rahu: -3, vedic.Ketu: -3, vedic.Jupiter: 0} {
		want := slope / 60 * centuries
		if d := signed(got[body] - raw[body]); math.Abs(d-want) > 1e-9 {
			t.Errorf("%s shifted %.6f°, want %.6f°", body, d, want)
		}
	}
	if raw[vedic.Saturn] != base.Longitudes(at)[vedic.Saturn] {
		t.Error("raw longitudes must equal the uncorrected engine")
	}
}

// Round trip with synthetic data (not real charts): charts generated by an
// engine with known bija must verify cleanly and let FitBija recover it.
func TestReferenceRoundTripAndFit(t *testing.T) {
	truth, err := New(embeddedOverrides, "SATURN,10\nRAHU,-5\nJUPITER,-4")
	if err != nil {
		t.Fatal(err)
	}
	var b strings.Builder
	b.WriteString(strings.Join(ReferenceColumns, ",") + "\n")
	cell := func(lon float64) string {
		p := vedic.Place(lon)
		return fmt.Sprintf("%d@%.6f", p.Rasi, p.Degree)
	}
	for i := range 12 {
		local := time.Date(1950+i*6, time.Month(1+i), 3+i*2, 4+i, 10, 0, 0, time.FixedZone("", 19800))
		lon := truth.Longitudes(local)
		lagna, _ := truth.Lagna(local, 9.66, 80.02)
		moon := vedic.Place(lon[vedic.Moon])
		fmt.Fprintf(&b, "synthetic %d,%s,%s,Asia/Kolkata,+05:30,9.66,80.02,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%d,%d,0.01\n",
			i, local.Format(time.DateOnly), local.Format("15:04:05"), cell(lagna),
			cell(lon[vedic.Sun]), cell(lon[vedic.Moon]), cell(lon[vedic.Mars]), cell(lon[vedic.Mercury]),
			cell(lon[vedic.Jupiter]), cell(lon[vedic.Venus]), cell(lon[vedic.Saturn]), cell(lon[vedic.Rahu]),
			vedic.RasiNames[vedic.Place(lon[vedic.Ketu]).Rasi], moon.Nakshatra, moon.Pada)
	}
	refs, err := ParseReferenceCharts(strings.NewReader(b.String()))
	if err != nil || len(refs) != 12 {
		t.Fatalf("parse: %d charts, %v", len(refs), err)
	}
	for _, ref := range refs {
		for _, c := range truth.Verify(ref) {
			if !c.OK {
				t.Fatalf("%s %s %s: want %s got %s", c.Label, c.Body, c.Field, c.Want, c.Got)
			}
		}
	}
	want := map[vedic.Planet]float64{vedic.Saturn: 10, vedic.Rahu: -5, vedic.Jupiter: -4, vedic.Venus: 0, vedic.Sun: 0}
	for _, f := range engine(t).FitBija(refs) {
		if w, ok := want[f.Body]; ok && math.Abs(f.SlopeArcminPerCentury-w) > 0.01 {
			t.Errorf("%s fitted %.4f′/century, want %v", f.Body, f.SlopeArcminPerCentury, w)
		}
		if f.Body == vedic.Rahu && f.RasiOnly != 12 {
			t.Errorf("Ketu rasi-only cells should be folded into Rahu: %+v", f)
		}
	}
}

func TestReferenceParsingErrors(t *testing.T) {
	header := strings.Join(ReferenceColumns, ",") + "\n"
	row := func(cells map[int]string) string {
		r := []string{"x", "1990-01-01", "10:00", "Asia/Colombo", "", "7", "80", "5", "", "", "", "", "", "", "", "", "", "", "", ""}
		for i, v := range cells {
			r[i] = v
		}
		return strings.Join(r, ",") + "\n"
	}
	if refs, err := ParseReferenceCharts(strings.NewReader(header + row(nil))); err != nil || len(refs) != 1 || refs[0].Bodies[Lagna].Rasi != 5 {
		t.Fatalf("valid row: %v %v", refs, err)
	}
	if refs, _ := ParseReferenceCharts(strings.NewReader(header + row(map[int]string{8: "Simha@12:30"}))); refs[0].Bodies[vedic.Sun].Longitude() != 132.5 {
		t.Errorf("named rasi with degrees = %v", refs[0].Bodies[vedic.Sun])
	}
	for name, cells := range map[string]map[int]string{
		"bad zone":   {3: "Mars/Base"},
		"bad rasi":   {7: "13"},
		"bad degree": {7: "5@31"},
		"bad nak":    {17: "28"},
		"bad offset": {4: "5.5"},
		"nothing":    {7: ""},
		"bad date":   {1: "1990-02-30"},
	} {
		if _, err := ParseReferenceCharts(strings.NewReader(header + row(cells))); err == nil {
			t.Errorf("%s: expected an error", name)
		}
	}
	if _, err := ParseReferenceCharts(strings.NewReader("label,when\n")); err == nil {
		t.Error("wrong header should be rejected")
	}
}

func BenchmarkVakyaChart(b *testing.B) {
	e := engine(b)
	at := time.Date(1990, 6, 15, 4, 20, 0, 0, time.UTC)
	for b.Loop() {
		if _, err := e.Chart(at, 9.66, 80.01); err != nil {
			b.Fatal(err)
		}
	}
}

func TestDistanceToArc(t *testing.T) {
	for _, c := range []struct{ lon, start, span, want float64 }{
		{15, 0, 30, 0}, {30.5, 0, 30, 0.5}, {359.5, 0, 30, 0.5}, {120, 0, 30, 90}, {200, 0, 30, 160},
	} {
		if got := distanceToArc(c.lon, c.start, c.span); math.Abs(got-c.want) > 1e-9 {
			t.Errorf("distanceToArc(%v, %v, %v) = %v, want %v", c.lon, c.start, c.span, got, c.want)
		}
	}
}
