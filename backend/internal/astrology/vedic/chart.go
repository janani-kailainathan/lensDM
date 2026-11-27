package vedic

import (
	"fmt"
	"math"
)

// Position places a sidereal longitude in the chart.
type Position struct {
	Planet        Planet  `json:"planet,omitempty"`
	Longitude     float64 `json:"longitude"`
	Rasi          int     `json:"rasi"`
	RasiName      string  `json:"rasi_name"`
	Degree        float64 `json:"degree"` // within the rasi
	Nakshatra     int     `json:"nakshatra"`
	NakshatraName string  `json:"nakshatra_name"`
	Pada          int     `json:"pada"`
	Navamsa       int     `json:"navamsa"` // D9 rasi
	House         int     `json:"house,omitempty"`
}

// Chart is the sidereal birth chart both Vedic engines produce.
type Chart struct {
	System        string     `json:"system"` // VAKYA or THIRUKANITHAM
	Ayanamsa      float64    `json:"ayanamsa"`
	AyanamsaName  string     `json:"ayanamsa_name"`
	Lagna         Position   `json:"lagna"`
	Grahas        []Position `json:"grahas"` // Sun, Moon, Mars, Mercury, Jupiter, Venus, Saturn, Rahu, Ketu
	Rasi          int        `json:"rasi"`   // Moon sign
	RasiName      string     `json:"rasi_name"`
	Nakshatra     int        `json:"nakshatra"` // Janma nakshatra
	NakshatraName string     `json:"nakshatra_name"`
	Pada          int        `json:"pada"`
	Navamsa       []int      `json:"navamsa"` // D9 rasi of Lagna then each graha, same order as Grahas
	Dosha         Dosha      `json:"dosha"`
}

// Divisions in milli-arcseconds, so boundaries such as 30° (= Krittika
// pada 2) are exact instead of falling to floating-point rounding.
const (
	masPerDegree    = 3_600_000
	masPerRasi      = 30 * masPerDegree
	masPerNakshatra = 48_000_000 // 13°20′
	masPerPada      = 12_000_000 // 3°20′
	masPerNavamsa   = 12_000_000 // 3°20′
	masPerCircle    = 360 * masPerDegree
)

// Place computes rasi, nakshatra, pada and navamsa for a sidereal longitude.
func Place(lon float64) Position {
	mas := int64(math.Round(norm(lon)*masPerDegree)) % masPerCircle
	rasi := int(mas/masPerRasi) + 1
	nak := int(mas/masPerNakshatra) + 1
	return Position{
		Longitude:     float64(mas) / masPerDegree,
		Rasi:          rasi,
		RasiName:      RasiNames[rasi],
		Degree:        float64(mas%masPerRasi) / masPerDegree,
		Nakshatra:     nak,
		NakshatraName: NakshatraNames[nak],
		Pada:          int(mas%masPerNakshatra/masPerPada) + 1,
		Navamsa:       int(mas/masPerNavamsa)%12 + 1,
	}
}

// BuildChart assembles a chart from sidereal longitudes keyed by graha
// (all nine must be present) and the sidereal Lagna.
func BuildChart(system, ayanamsaName string, ayanamsa, lagna float64, lon map[Planet]float64) (Chart, error) {
	c := Chart{System: system, Ayanamsa: round(ayanamsa, 6), AyanamsaName: ayanamsaName, Lagna: Place(lagna)}
	c.Navamsa = append(c.Navamsa, c.Lagna.Navamsa)
	for _, g := range Grahas {
		l, ok := lon[g]
		if !ok {
			return Chart{}, fmt.Errorf("vedic: missing longitude for %s", g)
		}
		p := Place(l)
		p.Planet = g
		p.House = wholeSignHouse(c.Lagna.Rasi, p.Rasi)
		c.Grahas = append(c.Grahas, p)
		c.Navamsa = append(c.Navamsa, p.Navamsa)
	}
	moon := c.graha(Moon)
	c.Rasi, c.RasiName = moon.Rasi, moon.RasiName
	c.Nakshatra, c.NakshatraName, c.Pada = moon.Nakshatra, moon.NakshatraName, moon.Pada
	c.Dosha = ComputeDosha(c, DefaultRules())
	return c, nil
}

func (c Chart) graha(p Planet) Position {
	for _, g := range c.Grahas {
		if g.Planet == p {
			return g
		}
	}
	return Position{}
}

// wholeSignHouse counts signs from `from` to `to`, 1..12.
func wholeSignHouse(from, to int) int { return (to-from+12)%12 + 1 }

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

func round(x float64, places int) float64 {
	p := math.Pow(10, float64(places))
	return math.Round(x*p) / p
}
