// Package sky holds the pure-Go spherical astronomy shared by every chart
// engine: Julian days, sidereal time, obliquity, nutation, the Ascendant,
// Midheaven, Placidus house cusps and the Lahiri ayanamsa.
//
// All angles are in degrees. Formulas follow Meeus, "Astronomical
// Algorithms" (2nd ed.) unless noted.
package sky

import (
	"math"
	"time"
)

// J2000 is the Julian day of 2000-01-01 12:00 TT.
const J2000 = 2451545.0

const (
	deg2rad = math.Pi / 180
	rad2deg = 180 / math.Pi
)

// JulianDay returns the Julian day (UT) of t.
func JulianDay(t time.Time) float64 {
	t = t.UTC()
	return float64(t.Unix())/86400 + float64(t.Nanosecond())/86400e9 + 2440587.5
}

// Centuries returns Julian centuries since J2000 for the Julian day jd.
func Centuries(jd float64) float64 { return (jd - J2000) / 36525 }

// Norm reduces an angle to [0, 360).
func Norm(d float64) float64 {
	d = math.Mod(d, 360)
	if d < 0 {
		d += 360
	}
	if d >= 360 { // math.Mod can return 360-ε that rounds up to 360
		d = 0
	}
	return d
}

// Sin, Cos, Tan, Asin and Atan2 work in degrees.
func Sin(d float64) float64      { return math.Sin(d * deg2rad) }
func Cos(d float64) float64      { return math.Cos(d * deg2rad) }
func Tan(d float64) float64      { return math.Tan(d * deg2rad) }
func Asin(x float64) float64     { return math.Asin(clamp(x)) * rad2deg }
func Atan2(y, x float64) float64 { return math.Atan2(y, x) * rad2deg }
func clamp(x float64) float64    { return math.Max(-1, math.Min(1, x)) }
func Separation(a, b float64) float64 {
	d := math.Abs(Norm(a) - Norm(b))
	if d > 180 {
		d = 360 - d
	}
	return d
}

// MeanObliquity is the IAU 2006 mean obliquity of the ecliptic.
func MeanObliquity(jd float64) float64 {
	t := Centuries(jd)
	arcsec := 84381.406 - 46.836769*t - 0.0001831*t*t + 0.00200340*t*t*t
	return arcsec / 3600
}

// Nutation returns nutation in longitude (Δψ) and obliquity (Δε) using the
// four-term series of Meeus ch. 22 (accurate to ~0.5″, which is far below
// anything a horoscope can resolve).
func Nutation(jd float64) (dpsi, deps float64) {
	t := Centuries(jd)
	omega := 125.04452 - 1934.136261*t
	l := 280.4665 + 36000.7698*t
	lm := 218.3165 + 481267.8813*t
	dpsi = -17.20*Sin(omega) - 1.32*Sin(2*l) - 0.23*Sin(2*lm) + 0.21*Sin(2*omega)
	deps = 9.20*Cos(omega) + 0.57*Cos(2*l) + 0.10*Cos(2*lm) - 0.09*Cos(2*omega)
	return dpsi / 3600, deps / 3600
}

// TrueObliquity is the mean obliquity plus nutation in obliquity.
func TrueObliquity(jd float64) float64 {
	_, deps := Nutation(jd)
	return MeanObliquity(jd) + deps
}

// GMST is Greenwich mean sidereal time in degrees (Meeus 12.4).
func GMST(jd float64) float64 {
	t := Centuries(jd)
	return Norm(280.46061837 + 360.98564736629*(jd-J2000) + 0.000387933*t*t - t*t*t/38710000)
}

// GAST is Greenwich apparent sidereal time in degrees.
func GAST(jd float64) float64 {
	dpsi, _ := Nutation(jd)
	return Norm(GMST(jd) + dpsi*Cos(TrueObliquity(jd)))
}

// Ascendant is the ecliptic longitude rising in the east for local sidereal
// time ramc (degrees), obliquity eps and geographic latitude lat.
//
// The closed formula picks one of the two points where the ecliptic meets
// the horizon. Beyond the polar circles it can return the western (setting)
// point, so the result is checked against the hour angle and flipped to the
// eastern one when needed (found by comparison with Swiss Ephemeris).
func Ascendant(ramc, eps, lat float64) float64 {
	asc := Norm(Atan2(Cos(ramc), -(Sin(ramc)*Cos(eps) + Tan(lat)*Sin(eps))))
	if ra, _ := EclipticToEquatorial(asc, eps); Sin(Norm(ramc-ra)) > 0 { // positive hour angle = west
		asc = Norm(asc + 180)
	}
	return asc
}

// Midheaven is the ecliptic longitude culminating on the meridian.
func Midheaven(ramc, eps float64) float64 {
	return Norm(Atan2(Sin(ramc), Cos(ramc)*Cos(eps)))
}

// EclipticToEquatorial converts an ecliptic longitude (latitude 0) to right
// ascension and declination.
func EclipticToEquatorial(lon, eps float64) (ra, dec float64) {
	return Norm(Atan2(Sin(lon)*Cos(eps), Cos(lon))), Asin(Sin(eps) * Sin(lon))
}

// HouseSystem names the house division actually used.
type HouseSystem string

const (
	Placidus HouseSystem = "PLACIDUS"
	// Porphyry is used where Placidus is undefined (beyond the polar circles).
	Porphyry HouseSystem = "PORPHYRY"
)

// Houses returns the 12 house cusps (index 0 = 1st house = Ascendant).
// Placidus is undefined where some ecliptic degrees never rise or set
// (|lat| ≥ 90° − ε); there it falls back to Porphyry and says so.
func Houses(ramc, eps, lat float64) ([12]float64, HouseSystem) {
	asc, mc := Ascendant(ramc, eps, lat), Midheaven(ramc, eps)
	var c [12]float64
	c[0], c[9] = asc, mc
	system := Placidus
	if math.Abs(lat) >= 90-eps {
		system = Porphyry
		east := Norm(asc - mc) // MC → ASC quadrant
		west := Norm(Norm(mc+180) - asc)
		c[10], c[11] = Norm(mc+east/3), Norm(mc+2*east/3)
		c[1], c[2] = Norm(asc+west/3), Norm(asc+2*west/3)
	} else {
		c[10] = placidusCusp(ramc, eps, lat, func(dsa float64) float64 { return dsa / 3 })
		c[11] = placidusCusp(ramc, eps, lat, func(dsa float64) float64 { return 2 * dsa / 3 })
		c[1] = placidusCusp(ramc, eps, lat, func(dsa float64) float64 { return 60 + 2*dsa/3 })
		c[2] = placidusCusp(ramc, eps, lat, func(dsa float64) float64 { return 120 + dsa/3 })
	}
	c[3] = Norm(c[9] + 180)
	c[4] = Norm(c[10] + 180)
	c[5] = Norm(c[11] + 180)
	c[6] = Norm(c[0] + 180)
	c[7] = Norm(c[1] + 180)
	c[8] = Norm(c[2] + 180)
	return c, system
}

// placidusCusp iterates RA = RAMC + offset(DSA(δ)), where DSA is the
// diurnal semi-arc of the cusp's own ecliptic point.
func placidusCusp(ramc, eps, lat float64, offset func(dsa float64) float64) float64 {
	ra := Norm(ramc + offset(90))
	var lon float64
	for i := 0; i < 60; i++ {
		lon = Norm(Atan2(Sin(ra), Cos(ra)*Cos(eps)))
		dec := Asin(Sin(eps) * Sin(lon))
		dsa := 90 + Asin(Tan(lat)*Tan(dec))
		next := Norm(ramc + offset(dsa))
		if Separation(next, ra) < 1e-10 {
			ra = next
			break
		}
		ra = next
	}
	return Norm(Atan2(Sin(ra), Cos(ra)*Cos(eps)))
}

// HouseOf returns the 1-based house containing lon for the given cusps.
func HouseOf(lon float64, cusps [12]float64) int {
	for i := 0; i < 12; i++ {
		start, end := cusps[i], cusps[(i+1)%12]
		if Norm(lon-start) < Norm(end-start) {
			return i + 1
		}
	}
	return 1
}

// lahiriT0 and lahiriAt0 define the Lahiri (Chitrapaksha) ayanamsa the way
// the Indian Astronomical Ephemeris and Swiss Ephemeris do: 23°15′00.658″ on
// 1956-03-21 0h TT, less nutation (16.77″) to make it a mean value.
const (
	lahiriT0  = 2435553.5
	lahiriAt0 = 23.250182778 - 0.004658035
)

// precessionArcsec is IAU 1976 general precession in longitude since J2000.
func precessionArcsec(t float64) float64 {
	return 5029.0966*t + 1.11113*t*t - 0.000006*t*t*t
}

// LahiriAyanamsa returns the mean Lahiri ayanamsa for the Julian day jd.
// Subtract it from a mean-equinox longitude (apparent longitude − Δψ) to get
// the sidereal longitude. Agrees with Swiss Ephemeris SE_SIDM_LAHIRI to
// about an arcsecond over 1800–2100.
func LahiriAyanamsa(jd float64) float64 {
	return lahiriAt0 + (precessionArcsec(Centuries(jd))-precessionArcsec(Centuries(lahiriT0)))/3600
}

// MeanLunarNode is the longitude of the Moon's mean ascending node (Rahu),
// referred to the mean equinox of date (Meeus 47.7).
func MeanLunarNode(jd float64) float64 {
	t := Centuries(jd)
	return Norm(125.0445479 - 1934.1362891*t + 0.0020754*t*t + t*t*t/467441 - t*t*t*t/60616000)
}
