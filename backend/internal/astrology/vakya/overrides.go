package vakya

import (
	_ "embed"
	"encoding/csv"
	"errors"
	"fmt"
	"io"
	"strconv"
	"strings"
	"time"

	"lensdm/internal/astrology/vedic"
)

//go:embed vakya_overrides.csv
var embeddedOverrides string

// Overrides are data-only corrections loaded from vakya_overrides.csv:
//
//	vakya,<n>,,,<D:MM or decimal degrees>,<note>
//	    replaces Chandravakya n (1..248) with a printed table's value.
//	shift,<BODY>,<from YYYY-MM-DD>,<to YYYY-MM-DD>,<±arcminutes>,<note>
//	    adds a correction to BODY (SUN, MOON, MARS, MERCURY, JUPITER, VENUS,
//	    SATURN, RAHU, KETU or LAGNA) for births on those dates, inclusive,
//	    reckoned in Indian Standard Time as panchangams are.
//
// Lines starting with # are comments.
type Overrides struct {
	vakyas map[int]float64
	shifts []shift
}

type shift struct {
	body     vedic.Planet // "LAGNA" for the ascendant
	from, to time.Time    // [from, to) in UTC
	degrees  float64
	note     string
}

// Lagna is the pseudo-body name for Lagna shifts.
const Lagna vedic.Planet = "LAGNA"

var ist = time.FixedZone("IST", 5*3600+30*60)

// ParseOverrides reads the override CSV.
func ParseOverrides(r io.Reader) (*Overrides, error) {
	cr := csv.NewReader(r)
	cr.Comment = '#'
	cr.FieldsPerRecord = -1
	cr.TrimLeadingSpace = true
	o := &Overrides{vakyas: map[int]float64{}}
	for {
		rec, err := cr.Read()
		if errors.Is(err, io.EOF) {
			return o, nil
		}
		if err != nil {
			return nil, fmt.Errorf("vakya overrides: %w", err)
		}
		line, _ := cr.FieldPos(0)
		if len(rec) < 5 {
			return nil, fmt.Errorf("vakya overrides line %d: want type,key,from,to,value[,note]", line)
		}
		for i := range rec {
			rec[i] = strings.TrimSpace(rec[i])
		}
		if rec[0] == "type" { // header
			continue
		}
		if err := o.add(rec); err != nil {
			return nil, fmt.Errorf("vakya overrides line %d: %w", line, err)
		}
	}
}

func (o *Overrides) add(rec []string) error {
	note := ""
	if len(rec) > 5 {
		note = rec[5]
	}
	switch rec[0] {
	case "vakya":
		n, err := strconv.Atoi(rec[1])
		if err != nil || n < 1 || n > VakyaCount {
			return fmt.Errorf("vakya index %q must be 1..%d", rec[1], VakyaCount)
		}
		v, err := parseDegrees(rec[4])
		if err != nil {
			return err
		}
		o.vakyas[n] = v
	case "shift":
		body := vedic.Planet(strings.ToUpper(rec[1]))
		if body != Lagna && !isGraha(body) {
			return fmt.Errorf("unknown body %q", rec[1])
		}
		from, err := time.ParseInLocation(time.DateOnly, rec[2], ist)
		if err != nil {
			return fmt.Errorf("from date: %w", err)
		}
		to, err := time.ParseInLocation(time.DateOnly, rec[3], ist)
		if err != nil {
			return fmt.Errorf("to date: %w", err)
		}
		if to.Before(from) {
			return errors.New("to date is before from date")
		}
		arcmin, err := strconv.ParseFloat(rec[4], 64)
		if err != nil {
			return fmt.Errorf("shift %q must be signed arcminutes", rec[4])
		}
		o.shifts = append(o.shifts, shift{body: body, from: from.UTC(), to: to.AddDate(0, 0, 1).UTC(), degrees: arcmin / 60, note: note})
	default:
		return fmt.Errorf("unknown override type %q (want vakya or shift)", rec[0])
	}
	return nil
}

// Shift returns the summed correction (degrees) for body at instant t.
func (o *Overrides) Shift(body vedic.Planet, t time.Time) float64 {
	if o == nil {
		return 0
	}
	total := 0.0
	for _, s := range o.shifts {
		if s.body == body && !t.Before(s.from) && t.Before(s.to) {
			total += s.degrees
		}
	}
	return total
}

// Len reports how many vakya and shift rows are loaded.
func (o *Overrides) Len() (vakyas, shifts int) {
	if o == nil {
		return 0, 0
	}
	return len(o.vakyas), len(o.shifts)
}

// parseDegrees accepts "12:03" (degrees:minutes), "12:03:30" or "12.05".
func parseDegrees(s string) (float64, error) {
	parts := strings.Split(s, ":")
	if len(parts) == 1 {
		return strconv.ParseFloat(s, 64)
	}
	if len(parts) > 3 {
		return 0, fmt.Errorf("bad angle %q", s)
	}
	total := 0.0
	for i, p := range parts {
		v, err := strconv.ParseFloat(p, 64)
		if err != nil || v < 0 || (i > 0 && v >= 60) {
			return 0, fmt.Errorf("bad angle %q", s)
		}
		total += v / []float64{1, 60, 3600}[i]
	}
	return total, nil
}

func isGraha(p vedic.Planet) bool {
	for _, g := range vedic.Grahas {
		if g == p {
			return true
		}
	}
	return false
}
