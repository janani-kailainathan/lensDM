package vakya

import (
	"math"
)

// The Chandravakya method (Vararuchi): the Moon's true daily progress from
// an apogee passage is tabulated for 248 days, which is almost exactly nine
// anomalistic months. The Moon on any day is its longitude at the start of
// the current 248-day cycle (khanda) plus the vakya for the days elapsed.
//
// The traditional vakyas are mnemonic sentences rounded to the arcminute.
// Here they are regenerated from the Surya Siddhanta's own lunar constants
// (same rounding), so the table and the rest of the engine are one
// consistent model. Individual vakyas can be pinned to a printed table's
// values with `vakya` rows in vakya_overrides.csv.
const VakyaCount = 248

var (
	moonDaily      = 360.0 * revMoon / civilDaysPerMahayuga                   // ≈ 13°10′35″
	anomalyDaily   = 360.0 * (revMoon - revMoonApogee) / civilDaysPerMahayuga // ≈ 13°03′54″
	anomalyMonth   = 360 / anomalyDaily                                       // ≈ 27.5546 days
	khandaLength   = 9 * anomalyMonth                                         // ≈ 247.992 days
	firstApogeeDay = 90 / anomalyDaily                                        // apogee 90° ahead of the Moon at the epoch
)

// computedVakya returns the Moon's progress after n days from apogee,
// rounded to the arcminute like the traditional vakyas. Index 0 is 0.
func computedVakya(n int) float64 {
	k := anomalyDaily * float64(n)
	raw := moonDaily*float64(n) - asin(mandaMoon.at(k)/360*sin(k))
	return math.Round(raw*60) / 60
}

// vakyaTable holds vakyas 0..VakyaCount+2 (two extra points beyond 248 let
// the 4-point interpolation stay centred near the end of a khanda).
type vakyaTable [VakyaCount + 3]float64

func newVakyaTable(o *Overrides) vakyaTable {
	var t vakyaTable
	for n := range t {
		t[n] = computedVakya(n)
	}
	if o != nil {
		for n, v := range o.vakyas {
			t[n] = v
		}
	}
	return t
}

// at interpolates the table at fractional day d with a 4-point Lagrange
// polynomial. The table is cumulative (≈ 13°/day), so it is smooth.
func (t *vakyaTable) at(d float64) float64 {
	i := int(math.Floor(d))
	i = max(1, min(i, len(t)-3)) // points i-1 .. i+2
	x := d - float64(i)
	y0, y1, y2, y3 := t[i-1], t[i], t[i+1], t[i+2]
	return y0*(-x*(x-1)*(x-2)/6) +
		y1*((x+1)*(x-1)*(x-2)/2) +
		y2*(-(x+1)*x*(x-2)/2) +
		y3*((x+1)*x*(x-1)/6)
}

// VakyaMoon returns the Moon's sidereal longitude by the Chandravakya
// method and the khanda bookkeeping used (useful for verification).
func (e *Engine) vakyaMoon(a Ahargana) (lon float64, khandaStart Ahargana, day float64) {
	elapsed := a.Float() - firstApogeeDay
	k := math.Floor(elapsed / khandaLength)
	start := Ahargana{}.add(firstApogeeDay + k*khandaLength)
	day = a.Float() - start.Float()
	// At an apogee passage the true Moon equals the mean Moon.
	return norm(MeanMoon(start) + e.vakyas.at(day)), start, day
}
