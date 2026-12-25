package verification

import (
	"regexp"
	"strconv"
	"strings"
	"time"
)

// Document types.
const (
	IC       = "ic"
	Passport = "passport"
)

var (
	oldNIC         = regexp.MustCompile(`^[0-9]{9}[VX]$`)
	newNIC         = regexp.MustCompile(`^[0-9]{12}$`)
	passportNumber = regexp.MustCompile(`^[A-Z0-9]{5,20}$`)
	countryCode    = regexp.MustCompile(`^[A-Z]{2}$`)
	separators     = strings.NewReplacer(" ", "", "-", "")
)

// normalizeNumber returns the one form of a document number that we hash.
// Old Sri Lankan IC numbers become new ones, so both count as the same card.
func normalizeNumber(docType, country, number string) (string, error) {
	n := strings.ToUpper(separators.Replace(strings.TrimSpace(number)))
	switch {
	case docType == IC && country != "LK":
		return "", invalid("only Sri Lankan identity cards are accepted; use a passport instead")
	case docType == IC:
		if oldNIC.MatchString(n) {
			// YY DDD SSS C + V  ->  19YY DDD 0SSS C
			n = "19" + n[:5] + "0" + n[5:9]
		}
		if !newNIC.MatchString(n) {
			return "", invalid("the IC number must be 9 digits and V or X, or 12 digits")
		}
		if _, _, ok := nicBirth(n); !ok {
			return "", invalid("this is not a valid IC number")
		}
	case docType == Passport:
		if !countryCode.MatchString(country) {
			return "", invalid("country must be a two-letter code such as LK")
		}
		if !passportNumber.MatchString(n) {
			return "", invalid("the passport number must be 5 to 20 letters and digits")
		}
	default:
		return "", invalid("document_type must be ic or passport")
	}
	return n, nil
}

// nicBirth reads the date of birth and gender inside a 12-digit IC number:
// year, then day of the year, plus 500 for women. The day always counts
// 29 February, even in years without one.
func nicBirth(n string) (born time.Time, gender string, ok bool) {
	year, _ := strconv.Atoi(n[:4])
	day, _ := strconv.Atoi(n[4:7])
	gender = "male"
	if day > 500 {
		gender, day = "female", day-500
	}
	if year < 1900 || day < 1 || day > 366 {
		return born, "", false
	}
	inLeapYear := time.Date(2000, 1, day, 0, 0, 0, 0, time.UTC)
	born = time.Date(year, inLeapYear.Month(), inLeapYear.Day(), 0, 0, 0, 0, time.UTC)
	return born, gender, born.Month() == inLeapYear.Month()
}
