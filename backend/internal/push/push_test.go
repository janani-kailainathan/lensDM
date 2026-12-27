package push

import (
	"testing"
	"time"
)

func TestIsNight(t *testing.T) {
	for clock, want := range map[string]bool{"21:59": false, "22:00": true, "00:00": true, "06:59": true, "07:00": false, "12:00": false} {
		colombo := time.FixedZone("", 5*3600+1800)
		now, err := time.ParseInLocation("2006-01-02 15:04", "2026-12-27 "+clock, colombo)
		if err != nil {
			t.Fatal(err)
		}
		if got := isNight(now.UTC(), "Asia/Colombo"); got != want {
			t.Errorf("%s: %v", clock, got)
		}
	}
	if isNight(time.Now(), "Mars/Olympus") {
		t.Error("an unknown zone has no night")
	}
}
