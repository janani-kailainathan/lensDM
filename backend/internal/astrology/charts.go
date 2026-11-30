package astrology

import (
	"errors"
	"fmt"
	"time"

	"lensdm/internal/astrology/ephem"
	"lensdm/internal/astrology/numerology"
	"lensdm/internal/astrology/sky"
	"lensdm/internal/astrology/vakya"
	"lensdm/internal/astrology/vedic"
	"lensdm/internal/astrology/western"
)

// Chart algorithm versions. Bump one when its output can change; stored
// charts with an older version are recomputed from the raw birth details.
const (
	thiruVersion      = "lahiri-ae2.1.19-3"
	westernVersion    = "placidus-ae2.1.19-2"
	numerologyVersion = "1"
)

// Charts are everything pre-computed for one user.
type Charts struct {
	Birth      ResolvedBirth      `json:"birth"`
	VedicVakya vedic.Chart        `json:"vedic_vakya"`
	VedicThiru vedic.Chart        `json:"vedic_thirukanitham"`
	Western    western.Chart      `json:"western"`
	Numerology numerology.Profile `json:"numerology"`
}

// Versions records which algorithm produced each chart.
type Versions struct {
	Vakya      string `json:"vakya"`
	Thiru      string `json:"thirukanitham"`
	Western    string `json:"western"`
	Numerology string `json:"numerology"`
}

// CurrentVersions are the versions this binary computes.
func CurrentVersions() (Versions, error) {
	v, err := vakya.Default()
	if err != nil {
		return Versions{}, err
	}
	return Versions{Vakya: v.Version(), Thiru: thiruVersion, Western: westernVersion, Numerology: numerologyVersion}, nil
}

// Compute validates the birth details and computes every chart.
func Compute(b BirthDetails) (Charts, Versions, error) {
	if err := b.Normalize(); err != nil {
		return Charts{}, Versions{}, err
	}
	birth, err := b.Resolve()
	if err != nil {
		return Charts{}, Versions{}, err
	}
	versions, err := CurrentVersions()
	if err != nil {
		return Charts{}, Versions{}, err
	}
	localDate, _ := time.Parse(time.DateOnly, b.BirthDate)

	num, err := numerology.Compute(b.FullName, localDate)
	if errors.Is(err, numerology.ErrNoLatinLetters) {
		return Charts{}, Versions{}, invalid("full_name needs Latin letters (A–Z) for numerology")
	}
	if err != nil {
		return Charts{}, Versions{}, err
	}

	vk, _ := vakya.Default()
	vakyaChart, err := vk.Chart(birth.UTC, b.Latitude, b.Longitude)
	if err != nil {
		return Charts{}, Versions{}, fmt.Errorf("vakya chart: %w", err)
	}

	pos, err := ephem.Compute(birth.UTC)
	if err != nil {
		return Charts{}, Versions{}, err
	}
	thiru, err := thirukanitham(pos, b.Latitude, b.Longitude)
	if err != nil {
		return Charts{}, Versions{}, fmt.Errorf("thirukanitham chart: %w", err)
	}

	return Charts{
		Birth:      birth,
		VedicVakya: vakyaChart,
		VedicThiru: thiru,
		Western:    tropical(pos, b.Latitude, b.Longitude),
		Numerology: num,
	}, versions, nil
}

// thirukanitham builds the modern sidereal chart: apparent positions less
// nutation (mean equinox of date) less the Lahiri ayanamsa, with the mean
// lunar node for Rahu.
func thirukanitham(p ephem.Positions, lat, lon float64) (vedic.Chart, error) {
	dpsi, _ := sky.Nutation(p.JD)
	ayan := sky.LahiriAyanamsa(p.JD)
	sid := func(tropicalApparent float64) float64 { return sky.Norm(tropicalApparent - dpsi - ayan) }
	rahu := sky.Norm(sky.MeanLunarNode(p.JD) - ayan)
	ramc := sky.Norm(p.GAST + lon)
	lagna := sid(sky.Ascendant(ramc, sky.TrueObliquity(p.JD), lat))
	return vedic.BuildChart("THIRUKANITHAM", "LAHIRI", ayan, lagna, map[vedic.Planet]float64{
		vedic.Sun:     sid(p.Longitude[ephem.Sun]),
		vedic.Moon:    sid(p.Longitude[ephem.Moon]),
		vedic.Mars:    sid(p.Longitude[ephem.Mars]),
		vedic.Mercury: sid(p.Longitude[ephem.Mercury]),
		vedic.Jupiter: sid(p.Longitude[ephem.Jupiter]),
		vedic.Venus:   sid(p.Longitude[ephem.Venus]),
		vedic.Saturn:  sid(p.Longitude[ephem.Saturn]),
		vedic.Rahu:    rahu,
		vedic.Ketu:    sky.Norm(rahu + 180),
	})
}

// tropical builds the Western chart with Placidus houses.
func tropical(p ephem.Positions, lat, lon float64) western.Chart {
	eps := sky.TrueObliquity(p.JD)
	ramc := sky.Norm(p.GAST + lon)
	cusps, system := sky.Houses(ramc, eps, lat)
	c := western.Chart{
		Zodiac:      "TROPICAL",
		HouseSystem: string(system),
		Ascendant:   western.Place("ASCENDANT", cusps[0]),
		Midheaven:   western.Place("MIDHEAVEN", cusps[9]),
		Cusps:       make([]float64, 12),
	}
	for i, cusp := range cusps {
		c.Cusps[i] = western.Place("", cusp).Longitude
	}
	for b := ephem.Body(0); b < ephem.BodyCount; b++ {
		pl := western.Place(b.String(), p.Longitude[b])
		pl.House = sky.HouseOf(p.Longitude[b], cusps)
		c.Bodies = append(c.Bodies, pl)
	}
	c.SunSign = c.Bodies[ephem.Sun].Sign
	return c
}
