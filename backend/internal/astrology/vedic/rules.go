package vedic

import (
	"errors"
	"fmt"
	"slices"
)

// RuleConfig holds every regional convention used by porutham matching and
// dosha evaluation. DefaultRules is the Tamil / Sri Lankan convention; other
// regions get their own RuleConfig rather than code changes. Name is part of
// the match cache key, so give a changed ruleset a new name.
type RuleConfig struct {
	Name string `json:"name"`

	Rasi         RasiRules         `json:"rasi"`
	EkaNakshatra EkaNakshatraRules `json:"eka_nakshatra"`
	Papa         PapaRules         `json:"papa"`
	Sevvai       SevvaiRules       `json:"sevvai"`
	// RahuKetuHouses: Rahu or Ketu in these houses from Lagna is Rahu-Ketu dosha.
	RahuKetuHouses []int `json:"rahu_ketu_houses"`
}

// RasiRules grade the count of signs from the bride's rasi to the groom's.
// Count 1 (same rasi) is graded by the SameRasi fields; other counts not
// listed anywhere fail.
type RasiRules struct {
	// Same rasi, different nakshatra: grade when the groom's star is ahead
	// of (later than) the bride's, or behind it. Same rasi and same star
	// takes the Eka Nakshatra grade.
	SameRasiGroomAhead  Grade `json:"same_rasi_groom_ahead"`
	SameRasiGroomBehind Grade `json:"same_rasi_groom_behind"`

	Pass        []int `json:"pass"`        // UTTAMAM
	Conditional []int `json:"conditional"` // MADHYAMAM when Rasi Adhipathi is at least ConditionalLordGrade, else fail
	// ConditionalLordGrade is the weakest Rasi Adhipathi grade that rescues a
	// conditional count (MADHYAMAM: anything but an enemy pairing).
	ConditionalLordGrade Grade `json:"conditional_lord_grade"`
	Fail                 []int `json:"fail"` // documented explicitly; equivalent to unlisted
}

// EkaNakshatraRules grade a shared nakshatra (used for Dina, and for Rasi
// when the rasi is shared too).
type EkaNakshatraRules struct {
	Pass    []int `json:"pass"`    // UTTAMAM
	Fail    []int `json:"fail"`    // ADHAMAM
	Default Grade `json:"default"` // every other star
	// RajjuException: a shared star on the Pass list is exempt from the
	// (automatic) Rajju failure when the padas differ; identical padas are
	// flagged CONSULT_ASTROLOGER instead.
	RajjuException bool `json:"rajju_exception"`
}

// PapaRules define Papa Samyam: malefic points in Houses counted from Lagna,
// Moon and Venus, multiplied by each reference's weight.
type PapaRules struct {
	Houses       []int         `json:"houses"`
	FromLagna    float64       `json:"from_lagna"`
	FromMoon     float64       `json:"from_moon"`
	FromVenus    float64       `json:"from_venus"`
	PlanetPoints []PlanetPoint `json:"planet_points"`
	// Balanced when 0 ≤ groom − bride ≤ MaxGroomExcess, or
	// |groom − bride| ≤ Tolerance.
	MaxGroomExcess float64 `json:"max_groom_excess"`
	Tolerance      float64 `json:"tolerance"`
}

// PlanetPoint is one malefic's papa value.
type PlanetPoint struct {
	Planet Planet  `json:"planet"`
	Points float64 `json:"points"`
}

// SevvaiRules define Sevvai (Mars) dosha and its cancellations.
type SevvaiRules struct {
	Houses     []int    `json:"houses"`
	References []string `json:"references"` // any of LAGNA, MOON, VENUS
	// CancelSigns: Mars in these rasis cancels the dosha (own / exalted).
	CancelSigns []int `json:"cancel_signs"`
	// HouseSignExceptions: Mars in house H (from a reference) in one of
	// these rasis does not count from that reference.
	HouseSignExceptions map[int][]int `json:"house_sign_exceptions"`
	// JupiterCancels: Jupiter in Mars's rasi, or aspecting it (Jupiter's 5th,
	// 7th and 9th), cancels the dosha.
	JupiterCancels bool `json:"jupiter_cancels"`
	// MutualCancels: when both partners have active Sevvai dosha the doshas
	// cancel each other in matching.
	MutualCancels bool `json:"mutual_cancels"`
}

// DefaultRules is the Tamil / Sri Lankan convention.
func DefaultRules() RuleConfig {
	return RuleConfig{
		Name: "TAMIL_SRI_LANKA_2",
		Rasi: RasiRules{
			SameRasiGroomAhead:   Uttamam,
			SameRasiGroomBehind:  Madhyamam,
			Pass:                 []int{7, 9, 10, 11, 12},
			Conditional:          []int{2, 3, 4, 5, 6},
			ConditionalLordGrade: Madhyamam,
			Fail:                 []int{8},
		},
		EkaNakshatra: EkaNakshatraRules{
			// Rohini, Thiruvathirai, Magam, Hastham, Visakam, Thiruvonam,
			// Uthirattathi, Revathi.
			Pass: []int{4, 6, 10, 13, 16, 22, 26, 27},
			// Bharani, Ayilyam, Swathi, Kettai, Moolam, Avittam, Sathayam.
			Fail:           []int{2, 9, 15, 18, 19, 23, 24},
			Default:        Madhyamam,
			RajjuException: true,
		},
		Papa: PapaRules{
			Houses:    []int{1, 2, 4, 7, 8, 12},
			FromLagna: 1, FromMoon: 0.5, FromVenus: 0.5,
			PlanetPoints: []PlanetPoint{
				{Mars, 1}, {Rahu, 0.75}, {Ketu, 0.75}, {Saturn, 0.75}, {Sun, 0.5},
			},
			MaxGroomExcess: 1.5,
			Tolerance:      1.0,
		},
		Sevvai: SevvaiRules{
			Houses:      []int{2, 4, 7, 8, 12},
			References:  []string{"LAGNA", "MOON", "VENUS"},
			CancelSigns: []int{1, 8, 10}, // Mesha, Vrischika, Makara
			HouseSignExceptions: map[int][]int{
				2:  {3, 6},  // Mithuna, Kanni
				4:  {1, 8},  // Mesha, Vrischika
				7:  {4, 10}, // Kataka, Makara
				8:  {9, 12}, // Dhanus, Meena
				12: {2, 7},  // Rishabha, Thula
			},
			JupiterCancels: true,
			MutualCancels:  true,
		},
		RahuKetuHouses: []int{1, 2, 7, 8},
	}
}

// Validate checks a ruleset for impossible values.
func (r RuleConfig) Validate() error {
	var errs []error
	bad := func(format string, args ...any) { errs = append(errs, fmt.Errorf(format, args...)) }
	if r.Name == "" {
		bad("name is required")
	}
	inRange := func(field string, xs []int, lo, hi int) {
		for _, x := range xs {
			if x < lo || x > hi {
				bad("%s: %d outside %d..%d", field, x, lo, hi)
			}
		}
	}
	inRange("rasi.pass", r.Rasi.Pass, 1, 12)
	inRange("rasi.conditional", r.Rasi.Conditional, 1, 12)
	inRange("rasi.fail", r.Rasi.Fail, 1, 12)
	for _, c := range r.Rasi.Pass {
		if slices.Contains(r.Rasi.Conditional, c) || slices.Contains(r.Rasi.Fail, c) {
			bad("rasi count %d is listed twice", c)
		}
	}
	for _, list := range [][]int{r.Rasi.Pass, r.Rasi.Conditional, r.Rasi.Fail} {
		if slices.Contains(list, 1) {
			bad("rasi count 1 is graded by same_rasi_groom_ahead/behind, not the count lists")
		}
	}
	inRange("eka_nakshatra.pass", r.EkaNakshatra.Pass, 1, 27)
	inRange("eka_nakshatra.fail", r.EkaNakshatra.Fail, 1, 27)
	for _, n := range r.EkaNakshatra.Pass {
		if slices.Contains(r.EkaNakshatra.Fail, n) {
			bad("nakshatra %d both passes and fails", n)
		}
	}
	inRange("papa.houses", r.Papa.Houses, 1, 12)
	inRange("sevvai.houses", r.Sevvai.Houses, 1, 12)
	inRange("sevvai.cancel_signs", r.Sevvai.CancelSigns, 1, 12)
	inRange("rahu_ketu_houses", r.RahuKetuHouses, 1, 12)
	for h, signs := range r.Sevvai.HouseSignExceptions {
		inRange("sevvai.house_sign_exceptions key", []int{h}, 1, 12)
		inRange("sevvai.house_sign_exceptions", signs, 1, 12)
	}
	for _, ref := range r.Sevvai.References {
		if ref != "LAGNA" && ref != "MOON" && ref != "VENUS" {
			bad("sevvai.references: unknown %q", ref)
		}
	}
	for _, p := range r.Papa.PlanetPoints {
		if p.Points < 0 || !slices.Contains(Grahas[:], p.Planet) {
			bad("papa.planet_points: invalid %+v", p)
		}
	}
	if r.Papa.FromLagna < 0 || r.Papa.FromMoon < 0 || r.Papa.FromVenus < 0 || r.Papa.MaxGroomExcess < 0 || r.Papa.Tolerance < 0 {
		bad("papa weights must be non-negative")
	}
	for _, g := range []Grade{r.Rasi.ConditionalLordGrade, r.EkaNakshatra.Default, r.Rasi.SameRasiGroomAhead, r.Rasi.SameRasiGroomBehind} {
		if g != Uttamam && g != Madhyamam && g != Adhamam {
			bad("unknown grade %q", g)
		}
	}
	return errors.Join(errs...)
}
