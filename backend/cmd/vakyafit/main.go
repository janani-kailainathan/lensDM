// Command vakyafit checks the Vakya engine against reference charts and
// suggests bija slopes for internal/astrology/vakya/vakya_bija.csv.
//
//	go run ./cmd/vakyafit [-charts path/to/vakya_reference.csv]
package main

import (
	"flag"
	"fmt"
	"os"
	"text/tabwriter"

	"lensdm/internal/astrology/vakya"
)

func main() {
	path := flag.String("charts", "internal/astrology/vakya/testdata/vakya_reference.csv", "reference chart CSV")
	flag.Parse()
	if err := run(*path); err != nil {
		fmt.Fprintln(os.Stderr, "vakyafit:", err)
		os.Exit(1)
	}
}

func run(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	refs, err := vakya.ParseReferenceCharts(f)
	if err != nil {
		return err
	}
	if len(refs) == 0 {
		return fmt.Errorf("%s has no chart rows yet", path)
	}
	e, err := vakya.Default()
	if err != nil {
		return err
	}

	fmt.Printf("Engine %s, %d reference charts\n\n", e.Version(), len(refs))
	fmt.Println("Mismatches with the current engine (bija and overrides applied):")
	tw := tabwriter.NewWriter(os.Stdout, 2, 4, 2, ' ', 0)
	fmt.Fprintln(tw, "  line\tchart\tbody\tfield\treference\tengine\tnote")
	checks, bad := 0, 0
	for _, ref := range refs {
		for _, c := range e.Verify(ref) {
			checks++
			if c.OK {
				continue
			}
			bad++
			note := ""
			if c.NearBoundary {
				note = "near a boundary"
			}
			if c.Field == "LONGITUDE" {
				note = fmt.Sprintf("off %+.2f°", c.DiffDeg)
			}
			fmt.Fprintf(tw, "  %d\t%s\t%s\t%s\t%s\t%s\t%s\n", ref.Line, c.Label, c.Body, c.Field, c.Want, c.Got, note)
		}
	}
	tw.Flush()
	fmt.Printf("  %d of %d checks match\n\n", checks-bad, checks)

	fmt.Println("Bija fit (reference − raw Surya Siddhanta; needs placements with degrees):")
	tw = tabwriter.NewWriter(os.Stdout, 2, 4, 2, ' ', 0)
	fmt.Fprintln(tw, "  body\tsamples\trasi-only\tmean residual′\tstd dev′\tslope ′/century\tcurrent")
	fits := e.FitBija(refs)
	for _, fit := range fits {
		fmt.Fprintf(tw, "  %s\t%d\t%d\t%+.1f\t%.1f\t%+.3f\t%+.3f\n", fit.Body, fit.Samples, fit.RasiOnly,
			fit.MeanResidualArcmin, fit.StdDevArcmin, fit.SlopeArcminPerCentury, e.Bija()[fit.Body])
	}
	tw.Flush()

	fmt.Println("\nSuggested vakya_bija.csv rows for bodies with at least 3 samples (review")
	fmt.Println("before pasting; a large std dev means the drift is not a simple linear bija):")
	fmt.Println("body,arcmin_per_century,note")
	for _, fit := range fits {
		if fit.Samples < 3 {
			continue // too few placements with degrees to suggest anything
		}
		fmt.Printf("%s,%.3f,fitted from %d charts (std dev %.1f′)\n", fit.Body, fit.SlopeArcminPerCentury, fit.Samples, fit.StdDevArcmin)
	}
	return nil
}
