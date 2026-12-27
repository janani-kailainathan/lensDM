package profile

import (
	"context"
	"fmt"
	"regexp"
	"slices"
)

// usernameEnding is what every username ends with. The app shows it as a fixed
// part of the field, so people never type it.
const usernameEnding = ".lens"

var usernameStart = regexp.MustCompile(`^[a-z0-9]{1,20}$`)

// FreeUsername is a suggestion that nobody has yet.
type FreeUsername struct {
	Username string `json:"username"`
}

// FreeUsername suggests amaya.lens, or amaya2.lens and so on if that is taken.
// It holds nothing: someone else may still be faster.
func (s *Service) FreeUsername(ctx context.Context, name string) (FreeUsername, error) {
	if !usernameStart.MatchString(name) {
		return FreeUsername{}, invalid("name must be 1 to 20 small letters or digits")
	}
	for from := 1; ; from *= 10 {
		names := make([]string, 0, 50)
		for i := range 50 {
			if n := from + i; n == 1 {
				names = append(names, name+usernameEnding)
			} else {
				names = append(names, fmt.Sprintf("%s%d%s", name, n, usernameEnding))
			}
		}
		var taken []string
		if err := s.pool.QueryRow(ctx, `SELECT COALESCE(array_agg(handle), '{}') FROM profiles WHERE handle = ANY($1)`, names).Scan(&taken); err != nil {
			return FreeUsername{}, err
		}
		for _, n := range names {
			if handleFormat.MatchString(n) && !slices.Contains(taken, n) && !isReserved(n) {
				return FreeUsername{n}, nil
			}
		}
		if from >= 10000 { // 20 letters, 5 digits and the ending are the longest allowed
			return FreeUsername{}, invalid("no free username found for this name")
		}
	}
}
