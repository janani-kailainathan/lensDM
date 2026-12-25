package matching

import (
	"context"
	"encoding/json"
	"fmt"

	"lensdm/internal/astrology"
	"lensdm/internal/astrology/numerology"
	"lensdm/internal/astrology/vakya"
	"lensdm/internal/astrology/vedic"
	"lensdm/internal/astrology/western"
)

// Rule versions: bump when an engine's comparison logic changes.
const (
	poruthamRules = "porutham-3"
	synastryRules = "synastry-1"
	numerologyRul = "numerology-1"
)

// Verdicts.
const (
	VerdictRecommended    = "RECOMMENDED"
	VerdictAcceptable     = "ACCEPTABLE"
	VerdictNotRecommended = "NOT_RECOMMENDED"
	// VerdictConsultAstrologer: Vedic only — same star and same pada on an
	// otherwise exempt eka nakshatra; needs a human decision.
	VerdictConsultAstrologer = "CONSULT_ASTROLOGER"
)

// --- Vedic (shared by Vakya and Thirukanitham) -------------------------------

// VedicDetails is EngineResult.Details for the two Vedic engines.
type VedicDetails struct {
	BrideID  string               `json:"bride_id"`
	GroomID  string               `json:"groom_id"`
	Bride    VedicSummary         `json:"bride"`
	Groom    VedicSummary         `json:"groom"`
	Porutham vedic.PoruthamReport `json:"porutham"`
}

// VedicSummary is one partner's Moon sign, star, Lagna and dosha.
type VedicSummary struct {
	Rasi      string `json:"rasi"`
	Nakshatra string `json:"nakshatra"`
	Pada      int    `json:"pada"`
	Lagna     string `json:"lagna"`
}

func summarise(c vedic.Chart) VedicSummary {
	return VedicSummary{Rasi: c.RasiName, Nakshatra: c.NakshatraName, Pada: c.Pada, Lagna: c.Lagna.RasiName}
}

// roles orders a pair as bride and groom. Tamil porutham counts from the
// bride's star, so it needs one female and one male profile.
func roles(a, b UserProfile) (bride, groom UserProfile, ok bool) {
	switch {
	case a.Gender == Female && b.Gender == Male:
		return a, b, true
	case a.Gender == Male && b.Gender == Female:
		return b, a, true
	}
	return UserProfile{}, UserProfile{}, false
}

func evaluateVedic(id EngineID, version string, pick func(astrology.Charts) vedic.Chart, requester, target UserProfile, opts MatchOptions) (EngineResult, error) {
	res := EngineResult{Engine: id, Version: version, MaxScore: 10, DealbreakersFailed: []string{}}
	bride, groom, ok := roles(requester, target)
	if !ok {
		res.Status = StatusUnsupported
		res.Message = "10-porutham matching needs one female and one male profile"
		res.PassesDealbreakers = true
		return res, nil
	}
	rules := opts.VedicRules
	if rules.Name == "" {
		rules = vedic.DefaultRules()
	}
	report := vedic.Match(pick(bride.Charts), pick(groom.Charts), rules)
	res.Status = StatusOK
	res.Score = report.Points
	for _, p := range report.Poruthams {
		res.Factors = append(res.Factors, Factor{p.Name, string(p.Grade), p.Points})
	}

	sevvaiMismatch := opts.RequireSevvaiCompatible && !report.SevvaiCompatible
	switch {
	case report.RajjuStatus == vedic.RajjuFail || !report.VedhaiMatch || sevvaiMismatch:
		res.Verdict = VerdictNotRecommended
	case report.RajjuStatus == vedic.RajjuConsult:
		res.Verdict = VerdictConsultAstrologer
	case report.Points >= 7:
		res.Verdict = VerdictRecommended
	case report.Points >= 5:
		res.Verdict = VerdictAcceptable
	default:
		res.Verdict = VerdictNotRecommended
	}

	d := opts.Dealbreakers
	if d.RequireRajjuMatch && !report.RajjuMatch {
		res.DealbreakersFailed = append(res.DealbreakersFailed, "RAJJU")
	}
	if d.RequireVedhaiMatch && !report.VedhaiMatch {
		res.DealbreakersFailed = append(res.DealbreakersFailed, "VEDHAI")
	}
	if d.RequirePapaSamyam && !report.PapaSamyam {
		res.DealbreakersFailed = append(res.DealbreakersFailed, "PAPA_SAMYAM")
	}
	if sevvaiMismatch {
		res.DealbreakersFailed = append(res.DealbreakersFailed, "SEVVAI_DOSHA")
	}
	if d.MinPoruthams > 0 && report.Points < d.MinPoruthams {
		res.DealbreakersFailed = append(res.DealbreakersFailed, fmt.Sprintf("MIN_PORUTHAMS (%.1f < %.1f)", report.Points, d.MinPoruthams))
	}
	res.PassesDealbreakers = len(res.DealbreakersFailed) == 0

	details := VedicDetails{
		BrideID: bride.UserID, GroomID: groom.UserID,
		Bride: summarise(pick(bride.Charts)), Groom: summarise(pick(groom.Charts)),
		Porutham: report,
	}
	raw, err := json.Marshal(details)
	res.Details = raw
	return res, err
}

type vakyaMatcher struct{ version string }

func newVakyaMatcher() (vakyaMatcher, error) {
	e, err := vakya.Default()
	if err != nil {
		return vakyaMatcher{}, err
	}
	return vakyaMatcher{version: poruthamRules + "/" + e.Version()}, nil
}

func (vakyaMatcher) ID() EngineID      { return EngineVedicVakya }
func (m vakyaMatcher) Version() string { return m.version }
func (m vakyaMatcher) Evaluate(_ context.Context, requester, target UserProfile, opts MatchOptions) (EngineResult, error) {
	return evaluateVedic(m.ID(), m.version, func(c astrology.Charts) vedic.Chart { return c.VedicVakya }, requester, target, opts)
}

type thiruMatcher struct{}

func (thiruMatcher) ID() EngineID    { return EngineVedicThirukanitham }
func (thiruMatcher) Version() string { return poruthamRules + "/lahiri" }
func (m thiruMatcher) Evaluate(_ context.Context, requester, target UserProfile, opts MatchOptions) (EngineResult, error) {
	return evaluateVedic(m.ID(), m.Version(), func(c astrology.Charts) vedic.Chart { return c.VedicThiru }, requester, target, opts)
}

// --- Western synastry ------------------------------------------------------------

type westernMatcher struct{}

func (westernMatcher) ID() EngineID    { return EngineWesternSynastry }
func (westernMatcher) Version() string { return synastryRules }
func (m westernMatcher) Evaluate(_ context.Context, requester, target UserProfile, _ MatchOptions) (EngineResult, error) {
	r := western.Synastry(requester.Charts.Western, target.Charts.Western)
	res := EngineResult{
		Engine: m.ID(), Version: m.Version(), Status: StatusOK,
		Score: float64(r.Score), MaxScore: 100,
		PassesDealbreakers: true, DealbreakersFailed: []string{},
	}
	switch {
	case r.Score >= 65:
		res.Verdict = VerdictRecommended
	case r.Score >= 45:
		res.Verdict = VerdictAcceptable
	default:
		res.Verdict = VerdictNotRecommended
	}
	raw, err := json.Marshal(r)
	res.Details = raw
	return res, err
}

// --- Numerology --------------------------------------------------------------------

type numerologyMatcher struct{}

// NumerologyDetails is EngineResult.Details for NUMEROLOGY.
type NumerologyDetails struct {
	Primary   numerology.Comparison `json:"primary"`
	Secondary numerology.Comparison `json:"secondary"` // the other system, for reference only
}

func (numerologyMatcher) ID() EngineID    { return EngineNumerology }
func (numerologyMatcher) Version() string { return numerologyRul }
func (m numerologyMatcher) Evaluate(_ context.Context, requester, target UserProfile, opts MatchOptions) (EngineResult, error) {
	primary := opts.NumerologySystem
	if primary == "" {
		primary = numerology.Pythagorean
	}
	secondary := numerology.Chaldean
	if primary == numerology.Chaldean {
		secondary = numerology.Pythagorean
	}
	a, b := requester.Charts.Numerology, target.Charts.Numerology
	d := NumerologyDetails{Primary: numerology.Compare(a, b, primary), Secondary: numerology.Compare(a, b, secondary)}
	res := EngineResult{
		Engine: m.ID(), Version: m.Version(), Status: StatusOK,
		Score: float64(d.Primary.Score), MaxScore: 100,
		PassesDealbreakers: true, DealbreakersFailed: []string{},
	}
	switch {
	case d.Primary.Score >= 75:
		res.Verdict = VerdictRecommended
	case d.Primary.Score >= 55:
		res.Verdict = VerdictAcceptable
	default:
		res.Verdict = VerdictNotRecommended
	}
	raw, err := json.Marshal(d)
	res.Details = raw
	return res, err
}
