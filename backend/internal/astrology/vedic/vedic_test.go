package vedic

import (
	"testing"
)

func TestTablesAreConsistent(t *testing.T) {
	var ganaCount [3]int
	var rajjuCount [5]int
	for n := 1; n <= 27; n++ {
		ganaCount[nakshatraGana[n]]++
		rajjuCount[nakshatraRajju[n]]++
		if nakshatraYoni[n] == "" || NakshatraNames[n] == "" {
			t.Errorf("nakshatra %d has empty table entries", n)
		}
	}
	if ganaCount != [3]int{9, 9, 9} {
		t.Errorf("gana distribution %v, want 9 each", ganaCount)
	}
	if rajjuCount != [5]int{6, 6, 6, 6, 3} {
		t.Errorf("rajju distribution %v", rajjuCount)
	}
	for a, b := range yoniEnemies {
		if yoniEnemies[b] != a {
			t.Errorf("yoni enmity %s→%s not symmetric", a, b)
		}
	}
	for p, rel := range naturalRelation {
		if len(rel) != 6 {
			t.Errorf("%s has %d relations, want 6", p, len(rel))
		}
	}
}

func TestPlace(t *testing.T) {
	cases := []struct {
		lon                     float64
		rasi, nak, pada, navams int
	}{
		{0, 1, 1, 1, 1},
		{13.3333, 1, 1, 4, 4},
		{13.3334, 1, 2, 1, 5},
		{29.99, 1, 3, 1, 9},
		{30.0, 2, 3, 2, 10},  // Rishabha navamsa starts in Makara
		{123.5, 5, 10, 2, 2}, // Simha 3°30′ → Magha pada 2, navamsa Rishabha
		{359.99, 12, 27, 4, 12},
		{-0.5, 12, 27, 4, 12},
	}
	for _, c := range cases {
		p := Place(c.lon)
		if p.Rasi != c.rasi || p.Nakshatra != c.nak || p.Pada != c.pada || p.Navamsa != c.navams {
			t.Errorf("Place(%v) = rasi %d nak %d pada %d nav %d; want %d %d %d %d",
				c.lon, p.Rasi, p.Nakshatra, p.Pada, p.Navamsa, c.rasi, c.nak, c.pada, c.navams)
		}
	}
}

// chart builds a chart with the Moon at moonLon and the other grahas spread
// so that tests control only what matters.
func chart(t *testing.T, lagna, moonLon float64, overrides map[Planet]float64) Chart {
	t.Helper()
	lon := map[Planet]float64{Sun: 100, Moon: moonLon, Mars: 160, Mercury: 110, Jupiter: 250, Venus: 95, Saturn: 280, Rahu: 40, Ketu: 220}
	for p, v := range overrides {
		lon[p] = v
	}
	c, err := BuildChart("TEST", "none", 0, lagna, lon)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func grades(r PoruthamReport) map[string]Grade {
	m := map[string]Grade{}
	for _, p := range r.Poruthams {
		m[p.Name] = p.Grade
	}
	return m
}

func TestMatchKnownPairs(t *testing.T) {
	type want struct {
		points       float64
		rajju, vedha bool
		grades       map[string]Grade
	}
	cases := []struct {
		name      string
		brideMoon float64
		groomMoon float64
		want      want
	}{
		{
			// Ashwini (Mesha) bride, Bharani (Mesha) groom.
			name: "Ashwini-Bharani", brideMoon: 5, groomMoon: 20,
			want: want{points: 6.5, rajju: true, vedha: true, grades: map[string]Grade{
				"DINA": Uttamam, "GANA": Uttamam, "MAHENDRA": Adhamam, "STREE_DEERGHA": Adhamam,
				"YONI": Madhyamam, "RASI": Uttamam, "RASI_ADHIPATHI": Uttamam, "VASYA": Adhamam,
				"RAJJU": Uttamam, "VEDHAI": Uttamam}},
		},
		{
			// Ashwini bride, Jyeshtha groom: vedhai pair and same (Pada) rajju.
			name: "Ashwini-Jyeshtha", brideMoon: 5, groomMoon: 230,
			want: want{rajju: false, vedha: false, points: -1, grades: map[string]Grade{
				"RAJJU": Adhamam, "VEDHAI": Adhamam, "STREE_DEERGHA": Uttamam}},
		},
		{
			// Rohini both: auspicious same star, same rajju (Kantha) fails.
			name: "Rohini-Rohini", brideMoon: 45, groomMoon: 45,
			want: want{rajju: false, vedha: true, points: -1, grades: map[string]Grade{
				"DINA": Uttamam, "GANA": Uttamam, "YONI": Uttamam, "RAJJU": Adhamam}},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			r := Match(chart(t, 0, tc.brideMoon, nil), chart(t, 0, tc.groomMoon, nil), DefaultRules())
			if r.RajjuMatch != tc.want.rajju || r.VedhaiMatch != tc.want.vedha {
				t.Errorf("rajju %v vedhai %v, want %v %v", r.RajjuMatch, r.VedhaiMatch, tc.want.rajju, tc.want.vedha)
			}
			if tc.want.points >= 0 && r.Points != tc.want.points {
				t.Errorf("points = %v, want %v (%+v)", r.Points, tc.want.points, grades(r))
			}
			got := grades(r)
			for name, g := range tc.want.grades {
				if got[name] != g {
					t.Errorf("%s = %s, want %s", name, got[name], g)
				}
			}
			if len(r.Poruthams) != 10 {
				t.Errorf("%d poruthams", len(r.Poruthams))
			}
		})
	}
}

func TestRasiAndEkaNakshatraRules(t *testing.T) {
	cases := []struct {
		name             string
		brideMoon, groom float64
		porutham         string
		want             Grade
	}{
		// Count 2, lords Mars→Venus neutral both ways: conditional pass.
		{"count 2, neutral lords", 5, 35, "RASI", Madhyamam},
		// Count 2, Mithuna→Kataka: Mercury regards the Moon as an enemy.
		{"count 2, enemy lords", 65, 95, "RASI", Adhamam},
		// Count 8 (Mesha → Vrischika) is ashtama: strict fail.
		{"count 8 ashtama", 5, 215, "RASI", Adhamam},
		{"count 7", 5, 185, "RASI", Uttamam},
		{"count 12", 35, 5, "RASI", Uttamam},
		// Count 6, Rishabha → Thula: same lord (Venus) rescues it.
		{"count 6, same lord", 35, 185, "RASI", Madhyamam},
		// Count 5, Simha → Dhanus: Sun and Jupiter are mutual friends.
		{"count 5, friendly lords", 125, 245, "RASI", Madhyamam},
		// Same rasi, different star: groom ahead 1.0, behind 0.5.
		{"same rasi, groom ahead", 5, 20, "RASI", Uttamam},
		{"same rasi, groom behind", 20, 5, "RASI", Madhyamam},
		// Same rasi and star: the eka nakshatra grade.
		{"same rasi+star Rohini", 45, 46, "RASI", Uttamam},
		{"same rasi+star Bharani", 20, 21, "RASI", Adhamam},
		{"same rasi+star Ashwini", 5, 6, "RASI", Madhyamam},
		// Eka nakshatra.
		{"same star Rohini passes", 45, 46, "DINA", Uttamam},
		{"same star Bharani fails", 20, 21, "DINA", Adhamam},
		{"same star Ashwini is half", 5, 6, "DINA", Madhyamam},
	}
	for _, tc := range cases {
		r := Match(chart(t, 0, tc.brideMoon, nil), chart(t, 0, tc.groom, nil), DefaultRules())
		if got := grades(r)[tc.porutham]; got != tc.want {
			t.Errorf("%s: %s = %s, want %s", tc.name, tc.porutham, got, tc.want)
		}
	}
}

func TestRajjuEkaNakshatraException(t *testing.T) {
	// Rohini spans 40°–53°20′; pada 1 starts at 40°, pada 3 at 46°40′.
	// Bharani spans 13°20′–26°40′.
	cases := []struct {
		name         string
		bride, groom float64
		status       string
		match        bool
		grade        Grade
	}{
		{"Rohini, groom pada ahead", 41, 47, RajjuEkaException, true, Uttamam},
		{"Rohini, groom pada behind", 47, 41, RajjuEkaException, true, Uttamam},
		{"Rohini, same pada", 41, 42, RajjuConsult, false, Adhamam},
		{"Bharani (fail list), different padas", 14, 24, RajjuFail, false, Adhamam},
		{"Ashwini (half list), different padas", 1, 11, RajjuFail, false, Adhamam},
		{"different rajju", 5, 20, RajjuPass, true, Uttamam},
	}
	for _, tc := range cases {
		r := Match(chart(t, 0, tc.bride, nil), chart(t, 0, tc.groom, nil), DefaultRules())
		if r.RajjuStatus != tc.status || r.RajjuMatch != tc.match || grades(r)["RAJJU"] != tc.grade {
			t.Errorf("%s: status %s match %v grade %s; want %s %v %s", tc.name, r.RajjuStatus, r.RajjuMatch, grades(r)["RAJJU"], tc.status, tc.match, tc.grade)
		}
	}
	// The exception can be switched off.
	rules := DefaultRules()
	rules.EkaNakshatra.RajjuException = false
	if r := Match(chart(t, 0, 41, nil), chart(t, 0, 47, nil), rules); r.RajjuStatus != RajjuFail {
		t.Errorf("exception disabled: status %s", r.RajjuStatus)
	}
}

func TestSevvaiDosha(t *testing.T) {
	rules := DefaultRules()
	cases := []struct {
		name                     string
		lagna                    float64
		lon                      map[Planet]float64
		dosha, cancelled, active bool
	}{
		// Mesha Lagna, Mars in Kataka = 4th from Lagna; nothing cancels.
		{"4th from Lagna", 5, map[Planet]float64{Mars: 100}, true, false, true},
		// Mars exalted in Makara (4th from the Thula Moon).
		{"Mars in Makara", 5, map[Planet]float64{Mars: 280}, true, true, false},
		// Rishabha Lagna, Mars in Mithuna = 2nd: the 2nd-in-Mithuna exception.
		{"2nd in Mithuna exception", 35, map[Planet]float64{Mars: 65, Venus: 65}, true, true, false},
		// Jupiter in Vrischika aspects Kataka (its 9th).
		{"Jupiter aspect", 5, map[Planet]float64{Mars: 100, Jupiter: 220}, true, true, false},
		{"Jupiter conjunct", 5, map[Planet]float64{Mars: 100, Jupiter: 105}, true, true, false},
		// Mars in Simha: 5th from Mesha Lagna, 11th from Thula Moon, 2nd from Kataka
		// Venus; Jupiter in Makara (8th to Mars) does not aspect it.
		{"2nd from Venus counts", 5, map[Planet]float64{Mars: 130, Jupiter: 280}, true, false, true},
		{"no dosha", 5, map[Planet]float64{Mars: 130, Venus: 200}, false, false, false},
	}
	for _, tc := range cases {
		d := ComputeDosha(chart(t, tc.lagna, 200, tc.lon), rules)
		if d.SevvaiDosha != tc.dosha || d.SevvaiCancelled != tc.cancelled || d.SevvaiActive != tc.active {
			t.Errorf("%s: dosha=%v cancelled=%v active=%v (from %v, reasons %v)",
				tc.name, d.SevvaiDosha, d.SevvaiCancelled, d.SevvaiActive, d.SevvaiFrom, d.SevvaiCancelReasons)
		}
		if d.SevvaiCancelled && len(d.SevvaiCancelReasons) == 0 {
			t.Errorf("%s: cancelled without a reason", tc.name)
		}
	}
	// Rahu in Lagna → Rahu-Ketu dosha.
	if d := ComputeDosha(chart(t, 5, 200, map[Planet]float64{Rahu: 10, Ketu: 190}), rules); !d.RahuKetuDosha || !d.HasDosha {
		t.Errorf("Rahu in 1st: %+v", d)
	}
}

func TestSevvaiMutualCancellation(t *testing.T) {
	withDosha := chart(t, 5, 200, map[Planet]float64{Mars: 100})
	without := chart(t, 5, 200, map[Planet]float64{Mars: 130, Venus: 200})
	for _, tc := range []struct {
		name               string
		bride, groom       Chart
		mutual, compatible bool
	}{
		{"both", withDosha, withDosha, true, true},
		{"neither", without, without, false, true},
		{"bride only", withDosha, without, false, false},
		{"groom only", without, withDosha, false, false},
	} {
		r := Match(tc.bride, tc.groom, DefaultRules())
		if r.SevvaiMutuallyCancelled != tc.mutual || r.SevvaiCompatible != tc.compatible {
			t.Errorf("%s: mutual=%v compatible=%v", tc.name, r.SevvaiMutuallyCancelled, r.SevvaiCompatible)
		}
	}
}

func TestPapaPoints(t *testing.T) {
	// Lagna Mesha, Moon Thula, Venus Kataka. Mars Mesha, Saturn Thula, Rahu
	// Rishabha, Ketu Vrischika, Sun Kataka. Worked by hand:
	//   from Lagna: Mars 1 + Rahu .75 + Ketu .75 + Saturn .75 + Sun .5 = 3.75
	//   from Moon (×½): Mars(7) .5 + Rahu(8) .375 + Ketu(2) .375 + Saturn(1) .375 = 1.625
	//   from Venus (×½): Saturn(4) .375 + Sun(1) .25 = .625
	c := chart(t, 5, 200, map[Planet]float64{Mars: 10, Saturn: 190, Rahu: 40, Ketu: 220, Sun: 100})
	d := ComputeDosha(c, DefaultRules())
	if d.PapaPoints != 6 {
		t.Errorf("papa points = %v, want 6 (%+v)", d.PapaPoints, d.Breakdown)
	}
	sum := 0.0
	for _, e := range d.Breakdown {
		sum += e.Points
	}
	if round(sum, 4) != d.PapaPoints {
		t.Errorf("breakdown sums to %v, total %v", sum, d.PapaPoints)
	}
}

func TestPapaSamyamBalance(t *testing.T) {
	r := DefaultRules().Papa
	for _, c := range []struct {
		bride, groom float64
		want         bool
	}{
		{2, 2, true}, {2, 3.5, true}, {2, 3.6, false}, {3, 2, true}, {3, 1.9, false}, {0, 1, true}, {1.5, 0, false},
	} {
		if got := papaBalanced(c.bride, c.groom, r); got != c.want {
			t.Errorf("bride %v groom %v: balanced = %v, want %v", c.bride, c.groom, got, c.want)
		}
	}
}

func TestRulesValidate(t *testing.T) {
	if err := DefaultRules().Validate(); err != nil {
		t.Fatalf("default rules invalid: %v", err)
	}
	for name, mutate := range map[string]func(*RuleConfig){
		"no name":        func(r *RuleConfig) { r.Name = "" },
		"rasi overlap":   func(r *RuleConfig) { r.Rasi.Fail = append(r.Rasi.Fail, 7) },
		"rasi range":     func(r *RuleConfig) { r.Rasi.Pass = append(r.Rasi.Pass, 13) },
		"star both ways": func(r *RuleConfig) { r.EkaNakshatra.Fail = append(r.EkaNakshatra.Fail, 4) },
		"bad reference":  func(r *RuleConfig) { r.Sevvai.References = []string{"SUN"} },
		"negative":       func(r *RuleConfig) { r.Papa.FromMoon = -1 },
		"bad grade":      func(r *RuleConfig) { r.EkaNakshatra.Default = "MEH" },
		"count 1 listed": func(r *RuleConfig) { r.Rasi.Pass = append(r.Rasi.Pass, 1) },
		"bad same rasi":  func(r *RuleConfig) { r.Rasi.SameRasiGroomBehind = "" },
	} {
		r := DefaultRules()
		mutate(&r)
		if r.Validate() == nil {
			t.Errorf("%s: expected an error", name)
		}
	}
}
