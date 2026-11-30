package vakya

import (
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"math"
	"sort"
	"strconv"
	"strings"
	"time"
	_ "time/tzdata"

	"lensdm/internal/astrology/sky"
	"lensdm/internal/astrology/vedic"
)

// ReferenceChart is one horoscope transcribed from a printed Vakya
// panchangam or jathagam, used to verify the engine and fit its bija.
//
// CSV columns (one chart per row):
//
//	label, birth_date (YYYY-MM-DD), birth_time (HH:MM[:SS]), timezone (IANA),
//	utc_offset (optional, e.g. +05:30 — overrides the zone), latitude,
//	longitude, lagna, sun, moon, mars, mercury, jupiter, venus, saturn, rahu,
//	ketu, moon_nakshatra (1–27), moon_pada (1–4), tolerance_deg
//
// A body cell is empty (not checked), a rasi ("5" or "Simha"), or a rasi
// with the degrees inside it ("5@12:30", "Simha@12.5").
type ReferenceChart struct {
	Label         string
	Line          int
	Birth         time.Time // UTC
	Latitude      float64
	Longitude     float64
	Bodies        map[vedic.Planet]RefPosition // includes Lagna
	MoonNakshatra int
	MoonPada      int
	Tolerance     float64 // degrees; default 1
}

// RefPosition is a printed placement.
type RefPosition struct {
	Rasi      int
	Degree    float64 // within the rasi, if HasDegree
	HasDegree bool
}

// Longitude is the sidereal longitude (start of the rasi if no degree).
func (p RefPosition) Longitude() float64 { return float64(p.Rasi-1)*30 + p.Degree }

// ReferenceColumns is the CSV header.
var ReferenceColumns = []string{"label", "birth_date", "birth_time", "timezone", "utc_offset", "latitude", "longitude",
	"lagna", "sun", "moon", "mars", "mercury", "jupiter", "venus", "saturn", "rahu", "ketu",
	"moon_nakshatra", "moon_pada", "tolerance_deg"}

var bodyColumns = map[string]vedic.Planet{
	"lagna": Lagna, "sun": vedic.Sun, "moon": vedic.Moon, "mars": vedic.Mars, "mercury": vedic.Mercury,
	"jupiter": vedic.Jupiter, "venus": vedic.Venus, "saturn": vedic.Saturn, "rahu": vedic.Rahu, "ketu": vedic.Ketu,
}

// ParseReferenceCharts reads the reference CSV (header row required).
func ParseReferenceCharts(r io.Reader) ([]ReferenceChart, error) {
	cr := csv.NewReader(r)
	cr.Comment = '#'
	cr.TrimLeadingSpace = true
	cr.FieldsPerRecord = len(ReferenceColumns)
	header, err := cr.Read()
	if errors.Is(err, io.EOF) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("reference charts: %w", err)
	}
	for i, h := range header {
		if strings.TrimSpace(h) != ReferenceColumns[i] {
			return nil, fmt.Errorf("reference charts: column %d is %q, want %q", i+1, h, ReferenceColumns[i])
		}
	}
	var out []ReferenceChart
	for {
		rec, err := cr.Read()
		if errors.Is(err, io.EOF) {
			return out, nil
		}
		if err != nil {
			return nil, fmt.Errorf("reference charts: %w", err)
		}
		line, _ := cr.FieldPos(0)
		c, err := parseReferenceRow(rec)
		if err != nil {
			return nil, fmt.Errorf("reference charts line %d (%s): %w", line, rec[0], err)
		}
		c.Line = line
		out = append(out, c)
	}
}

func parseReferenceRow(rec []string) (ReferenceChart, error) {
	col := map[string]string{}
	for i, name := range ReferenceColumns {
		col[name] = strings.TrimSpace(rec[i])
	}
	c := ReferenceChart{Label: col["label"], Bodies: map[vedic.Planet]RefPosition{}, Tolerance: 1}

	var loc *time.Location
	if col["utc_offset"] != "" {
		off, err := time.Parse("-07:00", col["utc_offset"])
		if err != nil {
			return c, fmt.Errorf("utc_offset %q must look like +05:30", col["utc_offset"])
		}
		_, secs := off.Zone()
		loc = time.FixedZone(col["utc_offset"], secs)
	} else {
		var err error
		if loc, err = time.LoadLocation(col["timezone"]); err != nil {
			return c, fmt.Errorf("timezone %q: %w", col["timezone"], err)
		}
	}
	clock := col["birth_time"]
	if strings.Count(clock, ":") == 1 {
		clock += ":00"
	}
	local, err := time.ParseInLocation(time.DateTime, col["birth_date"]+" "+clock, loc)
	if err != nil {
		return c, fmt.Errorf("birth_date/birth_time: %w", err)
	}
	c.Birth = local.UTC()

	if c.Latitude, err = strconv.ParseFloat(col["latitude"], 64); err != nil || c.Latitude < -90 || c.Latitude > 90 {
		return c, fmt.Errorf("latitude %q", col["latitude"])
	}
	if c.Longitude, err = strconv.ParseFloat(col["longitude"], 64); err != nil || c.Longitude < -180 || c.Longitude > 180 {
		return c, fmt.Errorf("longitude %q", col["longitude"])
	}
	for name, body := range bodyColumns {
		if col[name] == "" {
			continue
		}
		p, err := parseRefPosition(col[name])
		if err != nil {
			return c, fmt.Errorf("%s: %w", name, err)
		}
		c.Bodies[body] = p
	}
	if v := col["moon_nakshatra"]; v != "" {
		if c.MoonNakshatra, err = strconv.Atoi(v); err != nil || c.MoonNakshatra < 1 || c.MoonNakshatra > 27 {
			return c, fmt.Errorf("moon_nakshatra %q must be 1..27", v)
		}
	}
	if v := col["moon_pada"]; v != "" {
		if c.MoonPada, err = strconv.Atoi(v); err != nil || c.MoonPada < 1 || c.MoonPada > 4 {
			return c, fmt.Errorf("moon_pada %q must be 1..4", v)
		}
	}
	if v := col["tolerance_deg"]; v != "" {
		if c.Tolerance, err = strconv.ParseFloat(v, 64); err != nil || c.Tolerance <= 0 {
			return c, fmt.Errorf("tolerance_deg %q", v)
		}
	}
	if len(c.Bodies) == 0 && c.MoonNakshatra == 0 {
		return c, errors.New("no placements to check")
	}
	return c, nil
}

func parseRefPosition(s string) (RefPosition, error) {
	rasiPart, degPart, hasDeg := strings.Cut(s, "@")
	var p RefPosition
	if n, err := strconv.Atoi(rasiPart); err == nil {
		p.Rasi = n
	} else {
		for i, name := range vedic.RasiNames {
			if i > 0 && strings.EqualFold(name, rasiPart) {
				p.Rasi = i
			}
		}
	}
	if p.Rasi < 1 || p.Rasi > 12 {
		return p, fmt.Errorf("rasi %q must be 1..12 or a rasi name", rasiPart)
	}
	if hasDeg {
		d, err := parseDegrees(degPart)
		if err != nil || d >= 30 {
			return p, fmt.Errorf("degree %q must be within 0..30 (D:MM or decimal)", degPart)
		}
		p.Degree, p.HasDegree = d, true
	}
	return p, nil
}

// Check is one compared placement.
type Check struct {
	Label        string
	Body         vedic.Planet
	Field        string // RASI, LONGITUDE, NAKSHATRA, PADA
	Want, Got    string
	DiffDeg      float64 // signed reference − engine, for LONGITUDE
	OK           bool
	NearBoundary bool // a rasi/nakshatra mismatch within tolerance of a boundary
}

// Verify compares the engine with one reference chart.
func (e *Engine) Verify(ref ReferenceChart) []Check {
	lon := e.Longitudes(ref.Birth)
	lon[Lagna], _ = e.Lagna(ref.Birth, ref.Latitude, ref.Longitude)
	bodies := make([]vedic.Planet, 0, len(ref.Bodies))
	for b := range ref.Bodies {
		bodies = append(bodies, b)
	}
	sort.Slice(bodies, func(i, j int) bool { return bodies[i] < bodies[j] })

	var out []Check
	for _, b := range bodies {
		want := ref.Bodies[b]
		got := vedic.Place(lon[b])
		c := Check{Label: ref.Label, Body: b, Field: "RASI", Want: vedic.RasiNames[want.Rasi], Got: got.RasiName, OK: got.Rasi == want.Rasi}
		if !c.OK {
			c.NearBoundary = distanceToArc(lon[b], float64(want.Rasi-1)*30, 30) <= ref.Tolerance
		}
		out = append(out, c)
		if want.HasDegree {
			diff := signed(want.Longitude() - lon[b])
			out = append(out, Check{Label: ref.Label, Body: b, Field: "LONGITUDE",
				Want: fmt.Sprintf("%.2f", want.Longitude()), Got: fmt.Sprintf("%.2f", lon[b]),
				DiffDeg: diff, OK: math.Abs(diff) <= ref.Tolerance})
		}
	}
	moon := vedic.Place(lon[vedic.Moon])
	if ref.MoonNakshatra > 0 {
		c := Check{Label: ref.Label, Body: vedic.Moon, Field: "NAKSHATRA",
			Want: vedic.NakshatraNames[ref.MoonNakshatra], Got: moon.NakshatraName, OK: moon.Nakshatra == ref.MoonNakshatra}
		if !c.OK {
			c.NearBoundary = distanceToArc(lon[vedic.Moon], float64(ref.MoonNakshatra-1)*360/27, 360.0/27) <= ref.Tolerance
		}
		out = append(out, c)
	}
	if ref.MoonPada > 0 {
		out = append(out, Check{Label: ref.Label, Body: vedic.Moon, Field: "PADA",
			Want: strconv.Itoa(ref.MoonPada), Got: strconv.Itoa(moon.Pada),
			OK: moon.Pada == ref.MoonPada && (ref.MoonNakshatra == 0 || moon.Nakshatra == ref.MoonNakshatra)})
	}
	return out
}

// BijaFit is the suggested bija for one body.
type BijaFit struct {
	Body                  vedic.Planet
	Samples               int     // reference longitudes used
	RasiOnly              int     // placements without degrees (not usable for fitting)
	MeanResidualArcmin    float64 // reference − raw engine
	StdDevArcmin          float64
	SlopeArcminPerCentury float64 // the value for vakya_bija.csv
}

// FitBija estimates bija slopes from reference longitudes: for each body,
// the mean of (reference − raw engine longitude) / centuries since Kali.
// Only placements with degrees count. Ketu samples are folded into Rahu.
func (e *Engine) FitBija(refs []ReferenceChart) []BijaFit {
	type acc struct {
		slopes, residuals []float64
		rasiOnly          int
	}
	accs := map[vedic.Planet]*acc{}
	for _, ref := range refs {
		raw := e.RawLongitudes(ref.Birth)
		centuries := centuriesSinceKali(AharganaFromJD(sky.JulianDay(ref.Birth)))
		for b, want := range ref.Bodies {
			if b == Lagna {
				continue
			}
			target, rawLon := b, raw[b]
			if b == vedic.Ketu {
				target = vedic.Rahu
			}
			a := accs[target]
			if a == nil {
				a = &acc{}
				accs[target] = a
			}
			if !want.HasDegree {
				a.rasiOnly++
				continue
			}
			res := signed(want.Longitude()-rawLon) * 60
			a.residuals = append(a.residuals, res)
			a.slopes = append(a.slopes, res/centuries)
		}
	}
	var out []BijaFit
	for _, b := range vedic.Grahas {
		a := accs[b]
		if a == nil {
			continue
		}
		f := BijaFit{Body: b, Samples: len(a.residuals), RasiOnly: a.rasiOnly}
		if f.Samples > 0 {
			f.MeanResidualArcmin = average(a.residuals)
			f.StdDevArcmin = stddev(a.residuals)
			f.SlopeArcminPerCentury = average(a.slopes)
		}
		out = append(out, f)
	}
	return out
}

func signed(d float64) float64 {
	d = math.Mod(d, 360)
	if d > 180 {
		d -= 360
	} else if d < -180 {
		d += 360
	}
	return d
}

// distanceToArc is how far lon lies outside the arc [start, start+span)
// (0 when inside).
func distanceToArc(lon, start, span float64) float64 {
	if norm(lon-start) < span {
		return 0
	}
	return math.Min(norm(start-lon), norm(lon-(start+span)))
}

func average(xs []float64) float64 {
	s := 0.0
	for _, x := range xs {
		s += x
	}
	return s / float64(len(xs))
}

func stddev(xs []float64) float64 {
	if len(xs) < 2 {
		return 0
	}
	m, s := average(xs), 0.0
	for _, x := range xs {
		s += (x - m) * (x - m)
	}
	return math.Sqrt(s / float64(len(xs)-1))
}
