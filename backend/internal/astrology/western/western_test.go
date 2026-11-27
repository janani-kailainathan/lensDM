package western

import "testing"

func chartWith(lon map[string]float64) Chart {
	c := Chart{Zodiac: "TROPICAL"}
	for _, p := range PersonalPlanets {
		c.Bodies = append(c.Bodies, Place(p, lon[p]))
	}
	return c
}

func TestPlace(t *testing.T) {
	for _, c := range []struct {
		lon  float64
		sign int
	}{{0, 1}, {29.999, 1}, {30, 2}, {359.9, 12}, {-10, 12}, {725, 1}} {
		if p := Place("X", c.lon); p.Sign != c.sign {
			t.Errorf("Place(%v).Sign = %d, want %d", c.lon, p.Sign, c.sign)
		}
	}
}

func TestSynastry(t *testing.T) {
	cases := []struct {
		name      string
		a, b      map[string]float64
		wantAsp   string
		wantAbove bool // score above 50?
	}{
		{"exact Sun-Moon trine", map[string]float64{"SUN": 10, "MOON": 200, "MERCURY": 300, "VENUS": 280, "MARS": 285},
			map[string]float64{"SUN": 95, "MOON": 130, "MERCURY": 45, "VENUS": 35, "MARS": 230}, "TRINE", true},
		{"Venus-Mars square", map[string]float64{"SUN": 10, "MOON": 200, "MERCURY": 300, "VENUS": 50, "MARS": 285},
			map[string]float64{"SUN": 105, "MOON": 335, "MERCURY": 225, "VENUS": 245, "MARS": 140}, "SQUARE", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			a, b := chartWith(tc.a), chartWith(tc.b)
			r := Synastry(a, b)
			if len(r.Aspects) == 0 || r.Aspects[0].Aspect != tc.wantAsp {
				t.Fatalf("strongest aspect = %+v, want %s", r.Aspects, tc.wantAsp)
			}
			if (r.Score > 50) != tc.wantAbove {
				t.Errorf("score %d (raw %v)", r.Score, r.Raw)
			}
			if r.Score < 0 || r.Score > 100 {
				t.Errorf("score %d out of range", r.Score)
			}
			if rev := Synastry(b, a); rev.Raw != r.Raw {
				t.Errorf("synastry not symmetric: %v vs %v", r.Raw, rev.Raw)
			}
		})
	}
}

func TestAspectOrbs(t *testing.T) {
	a := chartWith(map[string]float64{"SUN": 0, "MOON": 150, "MERCURY": 250, "VENUS": 300, "MARS": 330})
	b := chartWith(map[string]float64{"SUN": 7.9, "MOON": 40, "MERCURY": 100, "VENUS": 105, "MARS": 75})
	r := Synastry(a, b)
	found := false
	for _, x := range r.Aspects {
		if x.A == "SUN" && x.B == "SUN" {
			found = true
			if x.Aspect != "CONJUNCTION" || x.Orb != 7.9 {
				t.Errorf("Sun-Sun = %+v", x)
			}
		}
	}
	if !found {
		t.Error("7.9° conjunction is within the 8° orb and must be found")
	}
}
