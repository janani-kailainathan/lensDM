package verification

import (
	"testing"
	"time"
)

func TestNormalizeNumber(t *testing.T) {
	for _, tc := range []struct{ docType, country, in, want string }{
		{IC, "LK", "962851234v", "199628501234"}, // the same card in both formats
		{IC, "LK", "1996 2850 1234", "199628501234"},
		{IC, "LK", "96-285-1234 X", "199628501234"},
		{IC, "LK", "96285123V", ""},
		{IC, "LK", "199640001234", ""}, // day 400 does not exist
		{IC, "LK", "199600001234", ""},
		{IC, "IN", "199628501234", ""},
		{Passport, "LK", "n1234567", "N1234567"},
		{Passport, "lk", "N1234567", ""},
		{Passport, "LK", "N12<34567", ""},
		{"licence", "LK", "B1234567", ""},
	} {
		got, err := normalizeNumber(tc.docType, tc.country, tc.in)
		if got != tc.want || (err == nil) != (tc.want != "") {
			t.Errorf("%s %s %q = %q, %v; want %q", tc.docType, tc.country, tc.in, got, err, tc.want)
		}
	}
}

func TestNICBirth(t *testing.T) {
	for n, want := range map[string]struct {
		date, gender string
	}{
		"199600101234": {"1996-01-01", "male"},
		"199680001234": {"1996-10-26", "female"}, // leap year: day 300
		"199730001234": {"1997-10-26", "male"},   // ordinary year: still day 300
		"199706101234": {"1997-03-01", "male"},
		"199636601234": {"1996-12-31", "male"},
	} {
		born, gender, ok := nicBirth(n)
		if !ok || born.Format(time.DateOnly) != want.date || gender != want.gender {
			t.Errorf("%s = %s %s %v, want %v", n, born.Format(time.DateOnly), gender, ok, want)
		}
	}
	if _, _, ok := nicBirth("199706001234"); ok {
		t.Error("29 February 1997 does not exist")
	}
}
