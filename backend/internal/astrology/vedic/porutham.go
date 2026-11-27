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
	RajjuMatch    bool       `json:"rajju_match"` // PASS or PASS_EKA_NAKSHATRA_EXCEPTION
	RajjuStatus   string     `json:"rajju_status"`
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
	rj, rajjuStatus := rajjuWithException(bride, groom, rules.EkaNakshatra)
	ps := []Porutham{
		dina(bn, gn, count, rules.EkaNakshatra),
		ganaPorutham(bn, gn),
		mahendra(count),
		streeDeergha(count),
		yoni(bn, gn),
		rasiPorutham(br, gr, rcount, bn, gn, lord.Grade, rules),
		lord,
		vasyaPorutham(br, gr),
		rj,
		vedhai(bn, gn),
	}
	r := PoruthamReport{Rules: rules.Name, Poruthams: ps, EkaNakshatra: bn == gn}
	for i := range ps {
		ps[i].Points = ps[i].Grade.points()
		r.Points += ps[i].Points
	}
	r.RajjuStatus = rajjuStatus
	r.RajjuMatch = rajjuStatus == RajjuPass || rajjuStatus == RajjuEkaException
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
		p.Grade = ekaGrade(bn, eka)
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

// ekaGrade grades a nakshatra shared by bride and groom.
func ekaGrade(n int, eka EkaNakshatraRules) Grade {
	switch {
	case slices.Contains(eka.Pass, n):
		return Uttamam
	case slices.Contains(eka.Fail, n):
		return Adhamam
	}
	return eka.Default
}

func rasiPorutham(br, gr, rcount, bn, gn int, lordGrade Grade, all RuleConfig) Porutham {
	rules := all.Rasi
	p := Porutham{Name: "RASI", Detail: fmt.Sprintf("bride %s, groom %s, count %d", RasiNames[br], RasiNames[gr], rcount), Grade: Adhamam}
	switch {
	case rcount == 1 && bn == gn:
		p.Grade = ekaGrade(bn, all.EkaNakshatra)
		p.Detail += " (same rasi and star: eka nakshatra grade)"
	case rcount == 1 && gn > bn: // no rasi spans Revati→Ashwini, so star order is plain
		p.Grade = rules.SameRasiGroomAhead
		p.Detail += " (same rasi, groom's star ahead)"
	case rcount == 1:
		p.Grade = rules.SameRasiGroomBehind
		p.Detail += " (same rasi, groom's star behind)"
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

// Rajju statuses.
const (
	RajjuPass         = "PASS"
	RajjuFail         = "FAIL"
	RajjuEkaException = "PASS_EKA_NAKSHATRA_EXCEPTION"
	RajjuConsult      = "CONSULT_ASTROLOGER"
)

// rajjuWithException applies the Eka Nakshatra exception: a shared star on
// the pass list is exempt from the Rajju failure when the padas differ, and
// flagged for an astrologer when they are identical.
func rajjuWithException(bride, groom Chart, eka EkaNakshatraRules) (Porutham, string) {
	p := rajju(bride.Nakshatra, groom.Nakshatra)
	if p.Grade != Adhamam {
		return p, RajjuPass
	}
	if bride.Nakshatra != groom.Nakshatra || !eka.RajjuException || !slices.Contains(eka.Pass, bride.Nakshatra) {
		return p, RajjuFail
	}
	switch {
	case groom.Pada > bride.Pada:
		p.Grade = Uttamam
		p.Detail += fmt.Sprintf("; exempt: eka nakshatra %s, groom's pada %d ahead of bride's %d", NakshatraNames[bride.Nakshatra], groom.Pada, bride.Pada)
		return p, RajjuEkaException
	case groom.Pada < bride.Pada:
		p.Grade = Uttamam
		p.Detail += fmt.Sprintf("; exempt: eka nakshatra %s, groom's pada %d behind bride's %d (less preferred)", NakshatraNames[bride.Nakshatra], groom.Pada, bride.Pada)
		return p, RajjuEkaException
	}
	p.Detail += fmt.Sprintf("; eka nakshatra %s with the same pada %d: consult an astrologer", NakshatraNames[bride.Nakshatra], bride.Pada)
	return p, RajjuConsult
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
