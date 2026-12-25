package dbtest

import "testing"

func TestCheckName(t *testing.T) {
	for name, ok := range map[string]bool{
		"lensdm_test":  true,
		"lensdm":       false,
		"neondb":       false,
		"test":         false,
		"lensdm_test2": false,
		"":             false,
	} {
		if err := checkName(name); (err == nil) != ok {
			t.Errorf("checkName(%q) = %v, want allowed=%v", name, err, ok)
		}
	}
}
