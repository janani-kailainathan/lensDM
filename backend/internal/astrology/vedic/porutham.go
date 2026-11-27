package vedic

import (
	"fmt"
	"math"
	"slices"
)

// Grade is how well one porutham is satisfied.
type Grade string

const (
	Uttamam   Grade = "UTTAMAM"   // good: 1 point
	Madhyamam Grade = "MADHYAMAM" // average: ½ point
	Adhamam   Grade = "ADHAMAM"   // not matching: 0
)

func (g Grade) points() float64 {
	switch g {
	case Uttamam:
		return 1
	case Madhyamam:
		return 0.5
	}
	return 0
}

// Porutham is one of the ten agreements.
type Porutham struct {
	Name   string  `json:"name"`
	Grade  Grade   `json:"grade"`
	Points float64 `json:"points"`
	Detail string  `json:"detail"`
}

// PoruthamReport is the 10-porutham match of a bride and a groom. Counts run
// from the bride's nakshatra/rasi to the groom's, inclusive, as in Tamil
// practice.
type PoruthamReport struct {
	Rules         string     `json:"rules"`
	Poruthams     []Porutham `json:"poruthams"`
	Points        float64    `json:"points"` // out of 10
	EkaNakshatra  bool       `json:"eka_nakshatra"`
	RajjuMatch    bool       `json:"rajju_match"`
	VedhaiMatch   bool       `json:"vedhai_match"`
	BridePapa     float64    `json:"bride_papa_points"`
	GroomPapa     float64    `json:"groom_papa_points"`
	PapaSamyam    bool       `json:"papa_samyam"` // papa points balanced under the rules
	BrideDosha    Dosha      `json:"bride_dosha"`
	GroomDosha    Dosha      `json:"groom_dosha"`
	BrideHasDosha bool       `json:"bride_has_dosha"`
	GroomHasDosha bool       `json:"groom_has_dosha"`
	// SevvaiMutuallyCancelled: both have active Sevvai dosha, which cancel.
	SevvaiMutuallyCancelled bool `json:"sevvai_mutually_cancelled"`
	// SevvaiCompatible: neither has active Sevvai dosha, or they cancel.
	SevvaiCompatible bool `json:"sevvai_compatible"`
}

// Match evaluates the ten poruthams, Papa Samyam and Sevvai compatibility
// under a ruleset. Doshas are recomputed from the charts with these rules.
func Match(bride, groom Chart, rules RuleConfig) PoruthamReport {
	bn, gn := bride.Nakshatra, groom.Nakshatra
	br, gr := bride.Rasi, groom.Rasi
	count := (gn-bn+27)%27 + 1  // nakshatra count, bride → groom, 1..27
	rcount := (gr-br+12)%12 + 1 // rasi count, bride → groom, 1..12

	lord := rasiAdhipathi(br, gr)
	ps := []Porutham{
		dina(bn, gn, count, rules.EkaNakshatra),
		ganaPorutham(bn, gn),
		mahendra(count),
		streeDeergha(count),
		yoni(bn, gn),
		rasiPorutham(br, gr, rcount, lord.Grade, rules.Rasi),
		lord,
		vasyaPorutham(br, gr),
		rajju(bn, gn),
		vedhai(bn, gn),
	}
	r := PoruthamReport{Rules: rules.Name, Poruthams: ps, EkaNakshatra: bn == gn}
	for i := range ps {
		ps[i].Points = ps[i].Grade.points()
		r.Points += ps[i].Points
	}
	r.RajjuMatch = ps[8].Grade != Adhamam
	r.VedhaiMatch = ps[9].Grade != Adhamam
	r.BrideDosha, r.GroomDosha = ComputeDosha(bride, rules), ComputeDosha(groom, rules)
	r.BridePapa, r.GroomPapa = r.BrideDosha.PapaPoints, r.GroomDosha.PapaPoints
	r.PapaSamyam = papaBalanced(r.BridePapa, r.GroomPapa, rules.Papa)
	r.BrideHasDosha, r.GroomHasDosha = r.BrideDosha.HasDosha, r.GroomDosha.HasDosha
	b, g := r.BrideDosha.SevvaiActive, r.GroomDosha.SevvaiActive
	r.SevvaiMutuallyCancelled = b && g && rules.Sevvai.MutualCancels
	r.SevvaiCompatible = (!b && !g) || r.SevvaiMutuallyCancelled
	return r
}

func dina(bn, gn, count int, eka EkaNakshatraRules) Porutham {
	p := Porutham{Name: "DINA", Detail: fmt.Sprintf("count %d from bride's star", count)}
	switch {
	case bn == gn:
		p.Detail = "eka nakshatra (same star: " + NakshatraNames[bn] + ")"
		switch {
		case slices.Contains(eka.Pass, bn):
			p.Grade = Uttamam
		case slices.Contains(eka.Fail, bn):
			p.Grade = Adhamam
		default:
			p.Grade = eka.Default
		}
	case count%9 == 0 || count%9 == 2 || count%9 == 4 || count%9 == 6 || count%9 == 8:
		p.Grade = Uttamam
	default:
		p.Grade = Adhamam
	}
	return p
}

func ganaPorutham(bn, gn int) Porutham {
	b, g := nakshatraGana[bn], nakshatraGana[gn]
	p := Porutham{Name: "GANA", Detail: fmt.Sprintf("bride %s, groom %s", ganaNames[b], ganaNames[g])}
	switch {
	case b == g:
		p.Grade = Uttamam
	case b == deva && g == manushya:
		p.Grade = Uttamam
	case b == manushya && g == deva:
		p.Grade = Madhyamam
	default: // any pairing with exactly one Rakshasa
		p.Grade = Adhamam
	}
	return p
}

func mahendra(count int) Porutham {
	p := Porutham{Name: "MAHENDRA", Detail: fmt.Sprintf("count %d", count), Grade: Adhamam}
	if slices.Contains([]int{4, 7, 10, 13, 16, 19, 22, 25}, count) {
		p.Grade = Uttamam
	}
	return p
}

func streeDeergha(count int) Porutham {
	p := Porutham{Name: "STREE_DEERGHA", Detail: fmt.Sprintf("count %d", count)}
	switch {
	case count >= 13:
		p.Grade = Uttamam
	case count >= 7:
		p.Grade = Madhyamam
	default:
		p.Grade = Adhamam
	}
	return p
}

func yoni(bn, gn int) Porutham {
	b, g := nakshatraYoni[bn], nakshatraYoni[gn]
	p := Porutham{Name: "YONI", Detail: fmt.Sprintf("bride %s, groom %s", b, g)}
	switch {
	case b == g:
		p.Grade = Uttamam
	case yoniEnemies[b] == g:
		p.Grade = Adhamam
	default:
		p.Grade = Madhyamam
	}
	return p
}

func rasiPorutham(br, gr, rcount int, lordGrade Grade, rules RasiRules) Porutham {
	p := Porutham{Name: "RASI", Detail: fmt.Sprintf("bride %s, groom %s, count %d", RasiNames[br], RasiNames[gr], rcount), Grade: Adhamam}
	switch {
	case slices.Contains(rules.Pass, rcount):
		p.Grade = Uttamam
	case slices.Contains(rules.Conditional, rcount):
		if lordGrade.points() >= rules.ConditionalLordGrade.points() {
			p.Grade = Madhyamam
			p.Detail += " (conditional: Rasi Adhipathi passes)"
		} else {
			p.Detail += " (conditional: Rasi Adhipathi fails)"
		}
	case rcount == 8:
		p.Detail += " (ashtama rasi)"
	}
	return p
}

func rasiAdhipathi(br, gr int) Porutham {
	bl, gl := rasiLord[br], rasiLord[gr]
	p := Porutham{Name: "RASI_ADHIPATHI", Detail: fmt.Sprintf("lords %s and %s", bl, gl)}
	if bl == gl {
		p.Grade = Uttamam
		return p
	}
	a, b := naturalRelation[bl][gl], naturalRelation[gl][bl]
	switch {
	case a == enemy || b == enemy:
		p.Grade = Adhamam
	case a == friend && b == friend:
		p.Grade = Uttamam
	default:
		p.Grade = Madhyamam
	}
	return p
}

func vasyaPorutham(br, gr int) Porutham {
	p := Porutham{Name: "VASYA", Grade: Adhamam, Detail: fmt.Sprintf("bride %s, groom %s", RasiNames[br], RasiNames[gr])}
	switch {
	case slices.Contains(vasya[br], gr):
		p.Grade = Uttamam
	case slices.Contains(vasya[gr], br):
		p.Grade = Madhyamam
	}
	return p
}

func rajju(bn, gn int) Porutham {
	b, g := nakshatraRajju[bn], nakshatraRajju[gn]
	p := Porutham{Name: "RAJJU", Grade: Uttamam, Detail: fmt.Sprintf("bride %s, groom %s", rajjuNames[b], rajjuNames[g])}
	if b == g {
		p.Grade = Adhamam
		p.Detail += " (same rajju)"
	}
	return p
}

func vedhai(bn, gn int) Porutham {
	p := Porutham{Name: "VEDHAI", Grade: Uttamam, Detail: "no vedhai"}
	for _, v := range vedhaiPairs {
		if (v[0] == bn && v[1] == gn) || (v[0] == gn && v[1] == bn) {
			p.Grade = Adhamam
			p.Detail = fmt.Sprintf("%s and %s afflict each other", NakshatraNames[bn], NakshatraNames[gn])
		}
	}
	return p
}

// papaBalanced: 0 ≤ groom − bride ≤ MaxGroomExcess, or |groom − bride| ≤ Tolerance.
func papaBalanced(bride, groom float64, r PapaRules) bool {
	const eps = 1e-9
	diff := groom - bride
	return (diff >= -eps && diff <= r.MaxGroomExcess+eps) || math.Abs(diff) <= r.Tolerance+eps
}
