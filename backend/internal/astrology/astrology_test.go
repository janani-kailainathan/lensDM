package astrology

import (
	"errors"
	"reflect"
	"sync"
	"testing"
	"time"

	"lensdm/internal/astrology/sky"
)

func TestResolveHistoricalTimezones(t *testing.T) {
	cases := []struct {
		name      string
		tz        string
		date, tm  string
		offset    string // utc_offset hint
		wantUTC   string
		wantOff   string
		ambiguous bool
		err       error
	}{
		{"Colombo +06:00 era", "Asia/Colombo", "2000-01-01", "12:00", "", "2000-01-01T06:00:00Z", "+06:00", false, nil},
		{"Colombo before 1996", "Asia/Colombo", "1990-06-15", "09:45", "", "1990-06-15T04:15:00Z", "+05:30", false, nil},
		{"Colombo +06:30 summer 1996", "Asia/Colombo", "1996-08-01", "12:00", "", "1996-08-01T05:30:00Z", "+06:30", false, nil},
		// 1996-05-25 00:00 +05:30 → 01:00 +06:30: 00:00–00:59 never happened.
		{"Colombo skipped hour", "Asia/Colombo", "1996-05-25", "00:30", "", "", "", false, ErrNonexistentTime},
		// 1996-10-26 00:30 +06:30 → 00:00 +06:00: 00:00–00:29 happened twice.
		{"Colombo Oct 1996 overlap, earliest", "Asia/Colombo", "1996-10-26", "00:15", "", "1996-10-25T17:45:00Z", "+06:30", true, nil},
		{"Colombo Oct 1996 overlap, hinted", "Asia/Colombo", "1996-10-26", "00:15", "+06:00", "1996-10-25T18:15:00Z", "+06:00", true, nil},
		// 2006-04-15 00:30 +06:00 → 00:00 +05:30.
		{"Colombo 2006 overlap, earliest", "Asia/Colombo", "2006-04-15", "00:10", "", "2006-04-14T18:10:00Z", "+06:00", true, nil},
		{"Colombo 2006 overlap, hinted", "Asia/Colombo", "2006-04-15", "00:10", "+05:30", "2006-04-14T18:40:00Z", "+05:30", true, nil},
		{"Colombo after 2006", "Asia/Colombo", "2006-04-15", "01:00", "", "2006-04-14T19:30:00Z", "+05:30", false, nil},
		{"Colombo hint not in force", "Asia/Colombo", "2010-01-01", "10:00", "+06:00", "", "", false, ErrInvalidBirth},
		{"India wartime +06:30", "Asia/Kolkata", "1943-06-01", "10:00", "", "1943-06-01T03:30:00Z", "+06:30", false, nil},
		{"India IST", "Asia/Kolkata", "1975-03-10", "05:30", "", "1975-03-10T00:00:00Z", "+05:30", false, nil},
		{"Madras time 1900", "Asia/Kolkata", "1900-01-01", "12:00", "", "1900-01-01T06:38:50Z", "+05:21:10", false, nil},
		{"seconds accepted", "Asia/Kolkata", "1975-03-10", "05:30:15", "", "1975-03-10T00:00:15Z", "+05:30", false, nil},
		{"unknown zone", "Asia/Atlantis", "2000-01-01", "12:00", "", "", "", false, ErrInvalidBirth},
		{"bad date", "Asia/Colombo", "2000-02-30", "12:00", "", "", "", false, ErrInvalidBirth},
		{"bad time", "Asia/Colombo", "2000-02-01", "25:00", "", "", "", false, ErrInvalidBirth},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			b := BirthDetails{FullName: "Test", BirthDate: tc.date, BirthTime: tc.tm, Timezone: tc.tz, Latitude: 7, Longitude: 80, UTCOffset: tc.offset}
			if err := b.Normalize(); err != nil {
				t.Fatal(err)
			}
			got, err := b.Resolve()
			if tc.err != nil {
				if !errors.Is(err, tc.err) {
					t.Fatalf("err = %v, want %v", err, tc.err)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if s := got.UTC.Format(time.RFC3339); s != tc.wantUTC || got.UTCOffset != tc.wantOff || got.Ambiguous != tc.ambiguous {
				t.Errorf("got %s %s ambiguous=%v, want %s %s ambiguous=%v", s, got.UTCOffset, got.Ambiguous, tc.wantUTC, tc.wantOff, tc.ambiguous)
			}
		})
	}
}

func TestLocalMeanTime(t *testing.T) {
	// Chennai, 80.27°E: LMT = UTC + 5h21m04.8s.
	b := BirthDetails{FullName: "x", BirthDate: "1975-03-10", BirthTime: "05:30", Timezone: "Asia/Kolkata", Latitude: 13.08, Longitude: 80.27}
	_ = b.Normalize()
	got, err := b.Resolve()
	if err != nil {
		t.Fatal(err)
	}
	if got.LocalMeanTime != "1975-03-10T05:21:04" {
		t.Errorf("LMT = %s", got.LocalMeanTime)
	}
}

func TestNormalizeRejects(t *testing.T) {
	base := BirthDetails{FullName: "A B", BirthDate: "2000-01-01", BirthTime: "10:00", Timezone: "Asia/Colombo", Latitude: 7, Longitude: 80}
	for name, mutate := range map[string]func(*BirthDetails){
		"no name":     func(b *BirthDetails) { b.FullName = "  " },
		"latitude":    func(b *BirthDetails) { b.Latitude = 91 },
		"longitude":   func(b *BirthDetails) { b.Longitude = -181 },
		"no timezone": func(b *BirthDetails) { b.Timezone = "" },
	} {
		b := base
		mutate(&b)
		if err := b.Normalize(); !errors.Is(err, ErrInvalidBirth) {
			t.Errorf("%s: err = %v", name, err)
		}
	}
}

func jaffna() BirthDetails {
	return BirthDetails{FullName: "Test Person", BirthDate: "1990-06-15", BirthTime: "09:50", Timezone: "Asia/Colombo", Latitude: 9.6615, Longitude: 80.0255}
}

func TestComputeCharts(t *testing.T) {
	c, v, err := Compute(jaffna())
	if err != nil {
		t.Fatal(err)
	}
	if v.Vakya == "" || v.Thiru == "" || v.Western == "" || v.Numerology == "" {
		t.Errorf("versions incomplete: %+v", v)
	}
	if c.Birth.UTC.Format(time.RFC3339) != "1990-06-15T04:20:00Z" {
		t.Errorf("birth UTC = %s", c.Birth.UTC)
	}
	if len(c.VedicVakya.Grahas) != 9 || len(c.VedicThiru.Grahas) != 9 || len(c.Western.Bodies) != 10 || len(c.Western.Cusps) != 12 {
		t.Fatal("incomplete charts")
	}
	// Lagna is computed from the same sky; the two systems differ by their
	// ayanamsas (Lahiri ≈ 23.7°, Surya Siddhanta ≈ 22.3° in 1990).
	diff := sky.Norm(c.VedicVakya.Lagna.Longitude - c.VedicThiru.Lagna.Longitude)
	want := c.VedicThiru.Ayanamsa - c.VedicVakya.Ayanamsa
	if sky.Separation(diff, want) > 0.001 {
		t.Errorf("lagna difference %.4f, ayanamsa difference %.4f", diff, want)
	}
	// Tropical = sidereal + ayanamsa (+ nutation) for the Sun.
	sunTrop := c.Western.Bodies[0].Longitude
	sunThiru := c.VedicThiru.Grahas[0].Longitude
	if d := sky.Separation(sunTrop-c.VedicThiru.Ayanamsa, sunThiru); d > 0.01 {
		t.Errorf("tropical/sidereal Sun mismatch %.4f°", d)
	}
	if c.Western.Ascendant.Longitude != c.Western.Cusps[0] || c.Western.SunSign != c.Western.Bodies[0].Sign {
		t.Error("western chart angles inconsistent")
	}
	if c.Numerology.Pythagorean.LifePath == 0 {
		t.Error("numerology missing")
	}
}

func TestComputeRejectsNonLatinName(t *testing.T) {
	b := jaffna()
	b.FullName = "தமிழ்"
	if _, _, err := Compute(b); !errors.Is(err, ErrInvalidBirth) {
		t.Errorf("err = %v", err)
	}
}

// Run with -race: chart computation (Cgo ephemeris + shared Vakya engine)
// must be safe and deterministic across goroutines.
func TestComputeConcurrently(t *testing.T) {
	inputs := []BirthDetails{jaffna()}
	for i, tz := range []string{"Asia/Kolkata", "Asia/Colombo", "Europe/London", "America/Toronto", "Australia/Sydney"} {
		b := jaffna()
		b.Timezone = tz
		b.BirthDate = time.Date(1960+i*9, time.Month(1+i*2), 3+i*4, 0, 0, 0, 0, time.UTC).Format(time.DateOnly)
		b.Latitude, b.Longitude = -30+float64(i)*17, -70+float64(i)*35
		inputs = append(inputs, b)
	}
	want := make([]Charts, len(inputs))
	for i, b := range inputs {
		var err error
		if want[i], _, err = Compute(b); err != nil {
			t.Fatal(err)
		}
	}
	var wg sync.WaitGroup
	var mu sync.Mutex
	var failures []string
	for g := range 24 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for k := range 20 {
				i := (g + k) % len(inputs)
				got, _, err := Compute(inputs[i])
				if err != nil || !reflect.DeepEqual(got, want[i]) {
					mu.Lock()
					failures = append(failures, inputs[i].Timezone)
					mu.Unlock()
					return
				}
			}
		}()
	}
	wg.Wait()
	if len(failures) > 0 {
		t.Errorf("%d goroutines saw different charts: %v", len(failures), failures)
	}
}

func BenchmarkCompute(b *testing.B) {
	in := jaffna()
	for b.Loop() {
		if _, _, err := Compute(in); err != nil {
			b.Fatal(err)
		}
	}
}
