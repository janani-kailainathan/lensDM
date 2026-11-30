package vakya

import (
	_ "embed"
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"math"
	"strconv"
	"strings"

	"lensdm/internal/astrology/vedic"
)

//go:embed vakya_bija.csv
var embeddedBija string

// Bija holds secular drift corrections: arcminutes per Julian century,
// counted from the Kali epoch, added to the raw Surya Siddhanta longitude.
// This is the classical form of a bija (a change to a planet's revolution
// number): the correction grows linearly with time, so a slope of
// −7′/century shifts a planet by about −6° in 2000 CE (51 centuries after
// the epoch). Ketu always follows Rahu.
type Bija map[vedic.Planet]float64

// ParseBija reads vakya_bija.csv: `body,arcmin_per_century[,note]`.
func ParseBija(r io.Reader) (Bija, error) {
	cr := csv.NewReader(r)
	cr.Comment = '#'
	cr.FieldsPerRecord = -1
	cr.TrimLeadingSpace = true
	b := Bija{}
	for {
		rec, err := cr.Read()
		if errors.Is(err, io.EOF) {
			return b, nil
		}
		if err != nil {
			return nil, fmt.Errorf("vakya bija: %w", err)
		}
		line, _ := cr.FieldPos(0)
		if len(rec) < 2 {
			return nil, fmt.Errorf("vakya bija line %d: want body,arcmin_per_century[,note]", line)
		}
		body := vedic.Planet(strings.ToUpper(strings.TrimSpace(rec[0])))
		if body == "BODY" {
			continue // header
		}
		if body == vedic.Ketu {
			return nil, fmt.Errorf("vakya bija line %d: set RAHU; Ketu always follows it", line)
		}
		if !isGraha(body) {
			return nil, fmt.Errorf("vakya bija line %d: unknown body %q", line, rec[0])
		}
		v, err := strconv.ParseFloat(strings.TrimSpace(rec[1]), 64)
		if err != nil || math.IsNaN(v) || math.IsInf(v, 0) {
			return nil, fmt.Errorf("vakya bija line %d: %q is not a number", line, rec[1])
		}
		if _, dup := b[body]; dup {
			return nil, fmt.Errorf("vakya bija line %d: %s listed twice", line, body)
		}
		b[body] = v
	}
}

// centuriesSinceKali converts an Ahargana to Julian centuries.
func centuriesSinceKali(a Ahargana) float64 { return a.Float() / 36525 }

// correction returns the bija shift in degrees for body at a.
func (b Bija) correction(body vedic.Planet, a Ahargana) float64 {
	if body == vedic.Ketu {
		body = vedic.Rahu
	}
	return b[body] / 60 * centuriesSinceKali(a)
}
