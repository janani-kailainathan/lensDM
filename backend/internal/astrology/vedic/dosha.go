package vedic

import (
	"fmt"
	"slices"
)

// Dosha summarises the malefic placements used for Papa Samyam and the
// Sevvai / Rahu-Ketu doshas. The rules (houses, weights, cancellations) come
// from a RuleConfig; charts store the result under DefaultRules, and
// matching recomputes it under whatever ruleset the match uses.
type Dosha struct {
	Rules string `json:"rules"`

	SevvaiDosha         bool     `json:"sevvai_dosha"`          // Mars in a dosha house from at least one reference
	SevvaiFrom          []string `json:"sevvai_from"`           // references that flag it, e.g. "LAGNA: house 7"
	SevvaiCancelled     bool     `json:"sevvai_cancelled"`      // every flag is excepted, or a global cancellation applies
	SevvaiCancelReasons []string `json:"sevvai_cancel_reasons"` // why it was cancelled
	SevvaiActive        bool     `json:"sevvai_active"`         // dosha and not cancelled

	RahuKetuDosha bool `json:"rahu_ketu_dosha"`
	HasDosha      bool `json:"has_dosha"` // active Sevvai or Rahu-Ketu

	PapaPoints float64     `json:"papa_points"`
	Breakdown  []PapaEntry `json:"breakdown"`
}

// PapaEntry is one malefic placement that contributes Papa points.
type PapaEntry struct {
	Planet Planet  `json:"planet"`
	From   string  `json:"from"` // LAGNA, MOON or VENUS
	House  int     `json:"house"`
	Points float64 `json:"points"`
}

// ComputeDosha evaluates a chart under a ruleset.
func ComputeDosha(c Chart, r RuleConfig) Dosha {
	refRasi := map[string]int{"LAGNA": c.Lagna.Rasi, "MOON": c.graha(Moon).Rasi, "VENUS": c.graha(Venus).Rasi}
	d := Dosha{Rules: r.Name, SevvaiFrom: []string{}, SevvaiCancelReasons: []string{}, Breakdown: []PapaEntry{}}

	// Papa points.
	for _, ref := range []struct {
		name   string
		weight float64
	}{{"LAGNA", r.Papa.FromLagna}, {"MOON", r.Papa.FromMoon}, {"VENUS", r.Papa.FromVenus}} {
		for _, pp := range r.Papa.PlanetPoints {
			h := wholeSignHouse(refRasi[ref.name], c.graha(pp.Planet).Rasi)
			if !slices.Contains(r.Papa.Houses, h) {
				continue
			}
			pts := pp.Points * ref.weight
			if pts == 0 {
				continue
			}
			d.PapaPoints += pts
			d.Breakdown = append(d.Breakdown, PapaEntry{Planet: pp.Planet, From: ref.name, House: h, Points: pts})
		}
	}
	d.PapaPoints = round(d.PapaPoints, 4)

	// Sevvai dosha: flag per reference, honouring house-sign exceptions.
	mars := c.graha(Mars).Rasi
	excepted := 0
	for _, ref := range r.Sevvai.References {
		h := wholeSignHouse(refRasi[ref], mars)
		if !slices.Contains(r.Sevvai.Houses, h) {
			continue
		}
		d.SevvaiDosha = true
		d.SevvaiFrom = append(d.SevvaiFrom, fmt.Sprintf("%s: house %d", ref, h))
		if slices.Contains(r.Sevvai.HouseSignExceptions[h], mars) {
			excepted++
			d.SevvaiCancelReasons = append(d.SevvaiCancelReasons,
				fmt.Sprintf("%s: Mars in house %d in %s (exception)", ref, h, RasiNames[mars]))
		}
	}
	if d.SevvaiDosha {
		global := false
		if slices.Contains(r.Sevvai.CancelSigns, mars) {
			global = true
			d.SevvaiCancelReasons = append(d.SevvaiCancelReasons, "Mars in "+RasiNames[mars])
		}
		if r.Sevvai.JupiterCancels {
			jup := c.graha(Jupiter).Rasi
			switch wholeSignHouse(jup, mars) {
			case 1:
				global = true
				d.SevvaiCancelReasons = append(d.SevvaiCancelReasons, "Jupiter conjunct Mars")
			case 5, 7, 9:
				global = true
				d.SevvaiCancelReasons = append(d.SevvaiCancelReasons,
					fmt.Sprintf("Jupiter aspects Mars (%s from Jupiter)", ordinal(wholeSignHouse(jup, mars))))
			}
		}
		d.SevvaiCancelled = global || excepted == len(d.SevvaiFrom)
	}
	d.SevvaiActive = d.SevvaiDosha && !d.SevvaiCancelled

	for _, p := range []Planet{Rahu, Ketu} {
		if slices.Contains(r.RahuKetuHouses, wholeSignHouse(c.Lagna.Rasi, c.graha(p).Rasi)) {
			d.RahuKetuDosha = true
		}
	}
	d.HasDosha = d.SevvaiActive || d.RahuKetuDosha
	return d
}

func ordinal(n int) string {
	switch n {
	case 1:
		return "1st"
	case 2:
		return "2nd"
	case 3:
		return "3rd"
	}
	return fmt.Sprintf("%dth", n)
}
