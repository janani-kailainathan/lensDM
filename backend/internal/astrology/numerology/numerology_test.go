package numerology

import (
	"testing"
	"time"
)

func date(y, m, d int) time.Time { return time.Date(y, time.Month(m), d, 0, 0, 0, 0, time.UTC) }

func TestCompute(t *testing.T) {
	cases := []struct {
		name string
		born time.Time
		sys  System
		want Numbers
	}{
		// J1 O6 H8 N5 S1 M4 I9 T2 H8 = 44 → 8; vowels O+I = 15 → 6.
		// 1990-07-15: 7 + 6 + (1990 → 19 → 1) = 14 → 5.
		{"John Smith", date(1990, 7, 15), Pythagorean, Numbers{LifePath: 5, BirthNumber: 6, Destiny: 8, SoulUrge: 6, DestinyCompound: 44, SoulUrgeCompound: 15}},
		// Chaldean: J1 O7 H5 N5 S3 M4 I1 T4 H5 = 35 → 8; vowels O+I = 8.
		{"John Smith", date(1990, 7, 15), Chaldean, Numbers{LifePath: 5, BirthNumber: 6, Destiny: 8, SoulUrge: 8, DestinyCompound: 35, SoulUrgeCompound: 8}},
		// 11 + 2 + (2007 → 9) = 22: a master number in Pythagorean only.
		// A1 N5 N5 L3 E5 E5 = 24 → 6 (same in both tables); vowels A+E+E = 11.
		{"Ann Lee", date(2007, 11, 2), Pythagorean, Numbers{LifePath: 22, BirthNumber: 2, Destiny: 6, SoulUrge: 11, DestinyCompound: 24, SoulUrgeCompound: 11}},
		{"Ann Lee", date(2007, 11, 2), Chaldean, Numbers{LifePath: 4, BirthNumber: 2, Destiny: 6, SoulUrge: 2, DestinyCompound: 24, SoulUrgeCompound: 11}},
		// Accents fold, other scripts are ignored: Z8 O6 E5 N5 G7 = 31 → 4;
		// vowels O+E = 11 (master). 1985-01-01: 1 + 1 + (1985 → 23 → 5) = 7.
		{"Zoë தமிழ் Ng", date(1985, 1, 1), Pythagorean, Numbers{LifePath: 7, BirthNumber: 1, Destiny: 4, SoulUrge: 11, DestinyCompound: 31, SoulUrgeCompound: 11}},
	}
	for _, tc := range cases {
		t.Run(tc.name+"/"+string(tc.sys), func(t *testing.T) {
			p, err := Compute(tc.name, tc.born)
			if err != nil {
				t.Fatal(err)
			}
			if got := p.For(tc.sys); got != tc.want {
				t.Errorf("got %+v\nwant %+v", got, tc.want)
			}
		})
	}
}

func TestNoLatinLetters(t *testing.T) {
	if _, err := Compute("தமிழ்", date(2000, 1, 1)); err != ErrNoLatinLetters {
		t.Errorf("err = %v", err)
	}
}

func TestReduce(t *testing.T) {
	for _, c := range []struct{ n, masters, plain int }{{9, 9, 9}, {10, 1, 1}, {11, 11, 2}, {29, 11, 2}, {38, 11, 2}, {22, 22, 4}, {33, 33, 6}, {99, 9, 9}, {1990, 1, 1}} {
		if got := Reduce(c.n, true); got != c.masters {
			t.Errorf("Reduce(%d, masters) = %d, want %d", c.n, got, c.masters)
		}
		if got := Reduce(c.n, false); got != c.plain {
			t.Errorf("Reduce(%d) = %d, want %d", c.n, got, c.plain)
		}
	}
}

func TestCompare(t *testing.T) {
	a, _ := Compute("John Smith", date(1990, 7, 15))
	if c := Compare(a, a, Pythagorean); c.Score != 100 || len(c.Pairs) != 4 {
		t.Errorf("self comparison = %+v", c)
	}
	b, _ := Compute("Ann Lee", date(2007, 11, 2))
	c1, c2 := Compare(a, b, Chaldean), Compare(b, a, Chaldean)
	if c1.Score != c2.Score || c1.Score < 50 || c1.Score > 100 {
		t.Errorf("scores %d / %d", c1.Score, c2.Score)
	}
	if Harmony(11, 4) != 1 || Harmony(1, 2) != 0.5 {
		t.Error("harmony table")
	}
}
