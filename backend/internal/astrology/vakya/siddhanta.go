// Package vakya is a deterministic, pure-Go Vakya engine: Surya Siddhanta
// mean motions counted by Ahargana (days elapsed since the Kali Yuga epoch),
// Manda and Sighra epicycle corrections for the planets, and Vararuchi's
// Chandravakya method for the Moon. An embedded CSV of overrides lets
// regional panchangam adjustments be applied without touching the code.
//
// Constants are from the Surya Siddhanta (Burgess' translation, ch. I–II).
// Longitudes are nirayana (sidereal) by construction; the Vakya ayanamsa is
// only needed for the Lagna, which is computed from the sayana sky.
package vakya

import (
	"math"
	"math/big"
)

const (
	// civilDaysPerMahayuga: savana days in 4,320,000 years.
	civilDaysPerMahayuga = 1_577_917_828
	// civilDaysPerKalpa: 1000 mahayugas, for the slow apsides.
	civilDaysPerKalpa = 1000 * civilDaysPerMahayuga
	// daysCreationToKali: days from the start of planetary motion to the Kali
	// Yuga epoch (1,955,880,000 years = 452.75 mahayugas).
	daysCreationToKali = 714_402_296_627

	// kaliEpochJD is mean midnight at Ujjain beginning 18 Feb 3102 BCE
	// (Julian), expressed as a UT Julian day.
	ujjainLongitude = 75.7683
	kaliEpochJD     = 588465.5 - ujjainLongitude/360
)

// Revolutions per mahayuga (planets, Moon's apogee and node) or per kalpa
// (planetary apsides).
const (
	revSun          = 4_320_000
	revMoon         = 57_753_336
	revMars         = 2_296_832
	revMercurySigh  = 17_937_060
	revJupiter      = 364_220
	revVenusSighra  = 7_022_376
	revSaturn       = 146_568
	revMoonApogee   = 488_203
	revMoonNode     = 232_238 // retrograde
	revLibration    = 600     // trepidation of the equinox (ayanamsa)
	kalpaSunApogee  = 387
	kalpaMarsApo    = 204
	kalpaMercuryApo = 368
	kalpaJupiterApo = 900
	kalpaVenusApo   = 535
	kalpaSaturnApo  = 39
)

// epicycle holds the Surya Siddhanta epicycle circumference in degrees at
// the end of the even and odd quadrants; the value in between varies with
// |sin kendra|.
type epicycle struct{ even, odd float64 }

func (e epicycle) at(kendra float64) float64 {
	return e.even - (e.even-e.odd)*math.Abs(sin(kendra))
}

var (
	mandaSun     = epicycle{14, 13 + 40.0/60}
	mandaMoon    = epicycle{32, 31 + 40.0/60}
	mandaMars    = epicycle{75, 72}
	mandaMercury = epicycle{30, 28}
	mandaJupiter = epicycle{33, 32}
	mandaVenus   = epicycle{12, 11}
	mandaSaturn  = epicycle{49, 48}

	sighraMars    = epicycle{235, 232}
	sighraMercury = epicycle{133, 132}
	sighraJupiter = epicycle{72, 70}
	sighraVenus   = epicycle{262, 260}
	sighraSaturn  = epicycle{40, 39}
)

// Ahargana is a moment counted in days since the Kali epoch. The integer and
// fractional parts are kept apart so mean longitudes are computed exactly.
type Ahargana struct {
	Days int64
	Frac float64 // [0, 1)
}

// AharganaFromJD converts a UT Julian day.
func AharganaFromJD(jd float64) Ahargana {
	d := jd - kaliEpochJD
	whole := math.Floor(d)
	return Ahargana{Days: int64(whole), Frac: d - whole}
}

// Float returns the Ahargana as days.
func (a Ahargana) Float() float64 { return float64(a.Days) + a.Frac }

// add shifts by a (possibly fractional, possibly negative) number of days.
func (a Ahargana) add(days float64) Ahargana {
	whole := math.Floor(days)
	f := a.Frac + (days - whole)
	carry := math.Floor(f)
	return Ahargana{Days: a.Days + int64(whole) + int64(carry), Frac: f - carry}
}

// revFraction returns frac(rev · (days0 + a) / period) in revolutions,
// exact in the integer part via big integers.
func revFraction(rev, period, days0 int64, a Ahargana) float64 {
	num := new(big.Int).Mul(big.NewInt(rev), new(big.Int).Add(big.NewInt(days0), big.NewInt(a.Days)))
	num.Mod(num, big.NewInt(period)) // Go's Mod is Euclidean: result ≥ 0
	f := float64(num.Int64())/float64(period) + float64(rev)*a.Frac/float64(period)
	return f - math.Floor(f)
}

// mean returns a mean longitude (degrees) for revolutions per mahayuga.
func mean(rev int64, a Ahargana) float64 {
	return 360 * revFraction(rev, civilDaysPerMahayuga, daysCreationToKali, a)
}

// apsis returns the longitude of a planet's mandocca (revolutions per kalpa).
func apsis(rev int64, a Ahargana) float64 {
	return 360 * revFraction(rev, civilDaysPerKalpa, daysCreationToKali, a)
}

// mandaCorrection is the equation of the centre to add to a longitude.
func mandaCorrection(lon, mandocca float64, e epicycle) float64 {
	k := norm(lon - mandocca)
	return -asin(e.at(k) / 360 * sin(k))
}

// sighraCorrection is the equation of conjunction to add to a longitude.
func sighraCorrection(lon, sighrocca float64, e epicycle) float64 {
	k := norm(sighrocca - lon)
	r := e.at(k) / 360
	return atan2(r*sin(k), 1+r*cos(k))
}

// MeanSun, MeanMoon, MoonApogee and Rahu are the basic mean longitudes.
func MeanSun(a Ahargana) float64    { return mean(revSun, a) }
func MeanMoon(a Ahargana) float64   { return mean(revMoon, a) }
func MoonApogee(a Ahargana) float64 { return mean(revMoonApogee, a) }

// Rahu is the Moon's mean ascending node; it moves retrograde.
func Rahu(a Ahargana) float64 { return norm(-mean(revMoonNode, a)) }

// TrueSun applies the manda correction to the mean Sun.
func TrueSun(a Ahargana) float64 {
	m := MeanSun(a)
	return norm(m + mandaCorrection(m, apsis(kalpaSunApogee, a), mandaSun))
}

// SiddhantaMoon is the Moon by direct manda correction; the engine itself
// uses the Chandravakya method (see chandravakya.go), which tabulates the
// same correction day by day.
func SiddhantaMoon(a Ahargana) float64 {
	m := MeanMoon(a)
	return norm(m + mandaCorrection(m, MoonApogee(a), mandaMoon))
}

type planetModel struct {
	mean, sighrocca float64
	apogee          float64
	manda, sighra   epicycle
}

func (p planetModel) trueLongitude() float64 {
	// Surya Siddhanta II.44–45: half sighra, half manda, full manda (on the
	// mean), full sighra.
	l1 := p.mean + sighraCorrection(p.mean, p.sighrocca, p.sighra)/2
	l2 := l1 + mandaCorrection(l1, p.apogee, p.manda)/2
	l3 := p.mean + mandaCorrection(l2, p.apogee, p.manda)
	return norm(l3 + sighraCorrection(l3, p.sighrocca, p.sighra))
}

// Planet longitudes. For Mercury and Venus the "mean planet" is the mean
// Sun and their own revolutions give the sighrocca; for Mars, Jupiter and
// Saturn the sighrocca is the mean Sun.
func Mars(a Ahargana) float64 {
	return planetModel{mean(revMars, a), MeanSun(a), apsis(kalpaMarsApo, a), mandaMars, sighraMars}.trueLongitude()
}

func Mercury(a Ahargana) float64 {
	return planetModel{MeanSun(a), mean(revMercurySigh, a), apsis(kalpaMercuryApo, a), mandaMercury, sighraMercury}.trueLongitude()
}

func Jupiter(a Ahargana) float64 {
	return planetModel{mean(revJupiter, a), MeanSun(a), apsis(kalpaJupiterApo, a), mandaJupiter, sighraJupiter}.trueLongitude()
}

func Venus(a Ahargana) float64 {
	return planetModel{MeanSun(a), mean(revVenusSighra, a), apsis(kalpaVenusApo, a), mandaVenus, sighraVenus}.trueLongitude()
}

func Saturn(a Ahargana) float64 {
	return planetModel{mean(revSaturn, a), MeanSun(a), apsis(kalpaSaturnApo, a), mandaSaturn, sighraSaturn}.trueLongitude()
}

// Ayanamsa is the Surya Siddhanta trepidation (III.9–12): the equinox
// librates ±27° with 600 cycles per mahayuga (54″ a year); it was zero in
// 499 CE and is positive (sayana = nirayana + ayanamsa) today.
func Ayanamsa(a Ahargana) float64 {
	phase := 360 * revFraction(revLibration, civilDaysPerMahayuga, daysCreationToKali, a)
	var bhuja float64
	switch {
	case phase < 90:
		bhuja = phase
	case phase < 180:
		bhuja = 180 - phase
	case phase < 270:
		bhuja = -(phase - 180)
	default:
		bhuja = -(360 - phase)
	}
	return -0.3 * bhuja
}

const (
	deg2rad = math.Pi / 180
	rad2deg = 180 / math.Pi
)

func sin(d float64) float64      { return math.Sin(d * deg2rad) }
func cos(d float64) float64      { return math.Cos(d * deg2rad) }
func asin(x float64) float64     { return math.Asin(math.Max(-1, math.Min(1, x))) * rad2deg }
func atan2(y, x float64) float64 { return math.Atan2(y, x) * rad2deg }
func norm(d float64) float64 {
	d = math.Mod(d, 360)
	if d < 0 {
		d += 360
	}
	if d >= 360 {
		d = 0
	}
	return d
}
