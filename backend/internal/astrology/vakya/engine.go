package vakya

import (
	"crypto/sha256"
	"encoding/hex"
	"strings"
	"sync"
	"time"

	"lensdm/internal/astrology/sky"
	"lensdm/internal/astrology/vedic"
)

// algorithmVersion changes whenever the computation changes. The full
// version also hashes the bija and override CSVs, so editing either
// invalidates stored charts.
const algorithmVersion = "ss3"

// Engine computes Vakya charts. It is immutable and safe for concurrent use.
type Engine struct {
	vakyas    vakyaTable
	overrides *Overrides
	bija      Bija
	version   string
}

// New builds an engine from overrides and bija CSV content.
func New(overridesCSV, bijaCSV string) (*Engine, error) {
	o, err := ParseOverrides(strings.NewReader(overridesCSV))
	if err != nil {
		return nil, err
	}
	b, err := ParseBija(strings.NewReader(bijaCSV))
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256([]byte(overridesCSV + "\x00" + bijaCSV))
	return &Engine{
		vakyas:    newVakyaTable(o),
		overrides: o,
		bija:      b,
		version:   algorithmVersion + "-" + hex.EncodeToString(sum[:4]),
	}, nil
}

var defaultEngine = sync.OnceValues(func() (*Engine, error) { return New(embeddedOverrides, embeddedBija) })

// Default returns the engine with the embedded vakya_overrides.csv and
// vakya_bija.csv.
func Default() (*Engine, error) { return defaultEngine() }

// Version identifies the algorithm and override data.
func (e *Engine) Version() string { return e.version }

// Vakya returns Chandravakya n (1..248) in degrees, after overrides.
func (e *Engine) Vakya(n int) float64 { return e.vakyas[n] }

// Bija returns the configured slopes (arcminutes per century).
func (e *Engine) Bija() Bija { return e.bija }

// Longitudes returns sidereal Vakya longitudes for all nine grahas: raw
// Surya Siddhanta, plus bija drift, plus any date-specific overrides.
func (e *Engine) Longitudes(t time.Time) map[vedic.Planet]float64 { return e.longitudes(t, true) }

// RawLongitudes omits the bija (overrides still apply); used to fit bija.
func (e *Engine) RawLongitudes(t time.Time) map[vedic.Planet]float64 { return e.longitudes(t, false) }

func (e *Engine) longitudes(t time.Time, withBija bool) map[vedic.Planet]float64 {
	a := AharganaFromJD(sky.JulianDay(t))
	moon, _, _ := e.vakyaMoon(a)
	rahu := Rahu(a)
	if withBija {
		rahu += e.bija.correction(vedic.Rahu, a)
	}
	lon := map[vedic.Planet]float64{
		vedic.Sun:     TrueSun(a),
		vedic.Moon:    moon,
		vedic.Mars:    Mars(a),
		vedic.Mercury: Mercury(a),
		vedic.Jupiter: Jupiter(a),
		vedic.Venus:   Venus(a),
		vedic.Saturn:  Saturn(a),
		vedic.Rahu:    rahu,
		vedic.Ketu:    norm(rahu + 180),
	}
	for p := range lon {
		if withBija && p != vedic.Rahu && p != vedic.Ketu {
			lon[p] += e.bija.correction(p, a)
		}
		lon[p] = norm(lon[p] + e.overrides.Shift(p, t))
	}
	return lon
}

// Lagna returns the sidereal ascendant: the sayana ascendant (mean equinox)
// less the Surya Siddhanta ayanamsa.
func (e *Engine) Lagna(t time.Time, lat, lon float64) (lagna, ayanamsa float64) {
	jd := sky.JulianDay(t)
	dpsi, _ := sky.Nutation(jd)
	ramc := sky.Norm(sky.GAST(jd) + lon)
	asc := sky.Ascendant(ramc, sky.TrueObliquity(jd), lat) - dpsi
	ayanamsa = Ayanamsa(AharganaFromJD(jd))
	return norm(asc - ayanamsa + e.overrides.Shift(Lagna, t)), ayanamsa
}

// Chart computes the Vakya birth chart for a UTC instant and place.
func (e *Engine) Chart(t time.Time, lat, lon float64) (vedic.Chart, error) {
	lagna, ayanamsa := e.Lagna(t, lat, lon)
	return vedic.BuildChart("VAKYA", "SURYA_SIDDHANTA", ayanamsa, lagna, e.Longitudes(t))
}
