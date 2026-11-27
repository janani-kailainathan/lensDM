// Package western holds the tropical (Western) chart and synastry scoring.
package western

import (
	"math"
	"sort"
)

// SignNames are the tropical signs, 1-based.
var SignNames = [13]string{"", "Aries", "Taurus", "Gemini", "Cancer", "Leo", "Virgo",
	"Libra", "Scorpio", "Sagittarius", "Capricorn", "Aquarius", "Pisces"}

// Placement is one body or angle in the chart.
type Placement struct {
	Body      string  `json:"body"`
	Longitude float64 `json:"longitude"`
	Sign      int     `json:"sign"`
	SignName  string  `json:"sign_name"`
	Degree    float64 `json:"degree"`
	House     int     `json:"house,omitempty"`
}

// Chart is a tropical birth chart.
type Chart struct {
	Zodiac      string      `json:"zodiac"`       // TROPICAL
	HouseSystem string      `json:"house_system"` // PLACIDUS, or PORPHYRY near the poles
	Ascendant   Placement   `json:"ascendant"`
	Midheaven   Placement   `json:"midheaven"`
	Cusps       []float64   `json:"cusps"`  // 12 house cusps, 1st first
	Bodies      []Placement `json:"bodies"` // Sun … Pluto
	SunSign     int         `json:"sun_sign"`
}

// Place builds a placement for a tropical longitude.
func Place(body string, lon float64) Placement {
	lon = math.Mod(math.Mod(lon, 360)+360, 360)
	sign := int(lon/30) + 1
	if sign > 12 {
		sign = 12
	}
	return Placement{Body: body, Longitude: round(lon), Sign: sign, SignName: SignNames[sign], Degree: round(math.Mod(lon, 30))}
}

// Body returns the named placement.
func (c Chart) Body(name string) (Placement, bool) {
	for _, p := range c.Bodies {
		if p.Body == name {
			return p, true
		}
	}
	return Placement{}, false
}

// Aspect kinds scored in synastry.
type Aspect struct {
	Name  string
	Angle float64
	Orb   float64 // maximum orb, degrees
	Tone  float64 // +1 harmonious … −1 tense
}

var Aspects = []Aspect{
	{"CONJUNCTION", 0, 8, 0.75},
	{"SEXTILE", 60, 5, 0.75},
	{"SQUARE", 90, 7, -1},
	{"TRINE", 120, 8, 1},
	{"OPPOSITION", 180, 8, -0.5},
}

// PersonalPlanets are compared between charts.
var PersonalPlanets = []string{"SUN", "MOON", "MERCURY", "VENUS", "MARS"}

// pairWeight emphasises the classic relationship contacts.
func pairWeight(a, b string) float64 {
	if a > b {
		a, b = b, a
	}
	switch a + "-" + b {
	case "MOON-SUN", "MARS-VENUS":
		return 3
	case "MOON-MOON", "MOON-VENUS", "SUN-VENUS":
		return 2
	case "SUN-SUN", "VENUS-VENUS", "MERCURY-MERCURY", "MARS-MOON":
		return 1.5
	}
	return 1
}

// InterAspect is one aspect between a planet of A and a planet of B.
type InterAspect struct {
	A        string  `json:"a"`
	B        string  `json:"b"`
	Aspect   string  `json:"aspect"`
	Orb      float64 `json:"orb"`
	Strength float64 `json:"strength"` // 1 exact … 0 at the edge of the orb
	Effect   float64 `json:"effect"`   // weight × tone × strength
}

// SynastryReport scores the inter-chart aspects.
type SynastryReport struct {
	Score       int           `json:"score"` // 0–100, 50 = neutral
	Raw         float64       `json:"raw"`
	Harmonious  int           `json:"harmonious"`
	Challenging int           `json:"challenging"`
	Aspects     []InterAspect `json:"aspects"` // strongest effect first
}

// Synastry compares the personal planets of two charts. Each pair takes the
// closest aspect within orb; effects are summed and squashed to 0–100 with
// tanh, so no single contact dominates. The scale is a heuristic: it ranks
// pairs consistently but is not a probability.
func Synastry(a, b Chart) SynastryReport {
	r := SynastryReport{Aspects: []InterAspect{}}
	for _, pa := range PersonalPlanets {
		la, okA := a.Body(pa)
		for _, pb := range PersonalPlanets {
			lb, okB := b.Body(pb)
			if !okA || !okB {
				continue
			}
			sep := separation(la.Longitude, lb.Longitude)
			best, bestOrb := Aspect{}, math.Inf(1)
			for _, asp := range Aspects {
				if orb := math.Abs(sep - asp.Angle); orb <= asp.Orb && orb < bestOrb {
					best, bestOrb = asp, orb
				}
			}
			if best.Name == "" {
				continue
			}
			strength := 1 - bestOrb/best.Orb
			effect := pairWeight(pa, pb) * best.Tone * strength
			r.Raw += effect
			if best.Tone > 0 {
				r.Harmonious++
			} else {
				r.Challenging++
			}
			r.Aspects = append(r.Aspects, InterAspect{A: pa, B: pb, Aspect: best.Name, Orb: round(bestOrb), Strength: round(strength), Effect: round(effect)})
		}
	}
	sort.SliceStable(r.Aspects, func(i, j int) bool { return math.Abs(r.Aspects[i].Effect) > math.Abs(r.Aspects[j].Effect) })
	r.Raw = round(r.Raw)
	r.Score = int(math.Round(50 + 50*math.Tanh(r.Raw/6)))
	return r
}

func separation(a, b float64) float64 {
	d := math.Abs(math.Mod(a-b, 360))
	if d > 180 {
		d = 360 - d
	}
	return d
}

func round(x float64) float64 { return math.Round(x*1e6) / 1e6 }
