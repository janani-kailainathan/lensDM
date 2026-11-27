// Package numerology computes Pythagorean and Chaldean core numbers and
// their pairwise harmony.
package numerology

import (
	"errors"
	"fmt"
	"math"
	"strings"
	"time"
)

// System selects the letter table.
type System string

const (
	Pythagorean System = "PYTHAGOREAN"
	Chaldean    System = "CHALDEAN"
)

// Pythagorean: A–I = 1–9, J–R = 1–9, S–Z = 1–8.
var pythagorean = letterTable("AJS", "BKT", "CLU", "DMV", "ENW", "FOX", "GPY", "HQZ", "IR")

// Chaldean: no letter is 9 (the number is held sacred).
var chaldean = letterTable("AIJQY", "BKR", "CGLS", "DMT", "EHNX", "UVW", "OZ", "FP")

func letterTable(groups ...string) map[rune]int {
	m := map[rune]int{}
	for i, g := range groups {
		for _, r := range g {
			m[r] = i + 1
		}
	}
	return m
}

// Numbers are the four core numbers in one system.
type Numbers struct {
	LifePath    int `json:"life_path"`
	BirthNumber int `json:"birth_number"`
	Destiny     int `json:"destiny"` // a.k.a. Expression: all letters
	SoulUrge    int `json:"soul_urge"`
	// Compound name totals before reduction (Chaldean readings use them).
	DestinyCompound  int `json:"destiny_compound"`
	SoulUrgeCompound int `json:"soul_urge_compound"`
}

// Profile is stored per user.
type Profile struct {
	NameUsed    string  `json:"name_used"` // letters A–Z actually counted
	Pythagorean Numbers `json:"pythagorean"`
	Chaldean    Numbers `json:"chaldean"`
}

// ErrNoLatinLetters means the name has nothing a letter table can score.
var ErrNoLatinLetters = errors.New("full name has no Latin letters for numerology")

// Compute builds the profile from a full name and the local birth date.
func Compute(fullName string, birthDate time.Time) (Profile, error) {
	letters := latinLetters(fullName)
	if letters == "" {
		return Profile{}, ErrNoLatinLetters
	}
	p := Profile{NameUsed: letters}
	p.Pythagorean = numbers(letters, birthDate, pythagorean, true)
	p.Chaldean = numbers(letters, birthDate, chaldean, false)
	return p, nil
}

// For returns the numbers of a system.
func (p Profile) For(s System) Numbers {
	if s == Chaldean {
		return p.Chaldean
	}
	return p.Pythagorean
}

func numbers(letters string, d time.Time, table map[rune]int, masters bool) Numbers {
	var all, vowels int
	for _, r := range letters {
		v := table[r]
		all += v
		if strings.ContainsRune("AEIOU", r) {
			vowels += v
		}
	}
	reduce := func(n int) int { return Reduce(n, masters) }
	y, m, day := d.Date()
	return Numbers{
		LifePath:         reduce(reduce(int(m)) + reduce(day) + reduce(digitSum(y))),
		BirthNumber:      reduce(day),
		Destiny:          reduce(all),
		SoulUrge:         reduce(vowels),
		DestinyCompound:  all,
		SoulUrgeCompound: vowels,
	}
}

// Reduce sums digits until one digit remains, keeping master numbers
// 11, 22 and 33 when masters is true.
func Reduce(n int, masters bool) int {
	for n > 9 {
		if masters && (n == 11 || n == 22 || n == 33) {
			return n
		}
		n = digitSum(n)
	}
	return n
}

func digitSum(n int) int {
	s := 0
	for n > 0 {
		s += n % 10
		n /= 10
	}
	return s
}

// latinLetters upper-cases the name and keeps A–Z, folding common accented
// Latin letters (é → E). Other scripts are ignored.
func latinLetters(name string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(name) {
		if f, ok := fold[r]; ok {
			r = f
		}
		if r >= 'A' && r <= 'Z' {
			b.WriteRune(r)
		}
	}
	return b.String()
}

var fold = func() map[rune]rune {
	m := map[rune]rune{}
	for base, variants := range map[rune]string{
		'A': "ÀÁÂÃÄÅĀĂĄ", 'C': "ÇĆĈĊČ", 'D': "ĎĐ", 'E': "ÈÉÊËĒĔĖĘĚ", 'G': "ĜĞĠĢ",
		'I': "ÌÍÎÏĨĪĬĮİ", 'N': "ÑŃŅŇ", 'O': "ÒÓÔÕÖØŌŎŐ", 'S': "ŚŜŞŠ", 'T': "ŢŤ",
		'U': "ÙÚÛÜŨŪŬŮŰŲ", 'Y': "ÝŸŶ", 'Z': "ŹŻŽ",
	} {
		for _, v := range variants {
			m[v] = base
		}
	}
	return m
}()

// Harmony of two single numbers uses the classic concord triads 1-5-7,
// 2-4-8 and 3-6-9: numbers in the same triad harmonise (1.0), others are
// neutral (0.5). Master numbers are compared by their root (11 → 2).
var triad = map[int]int{1: 0, 5: 0, 7: 0, 2: 1, 4: 1, 8: 1, 3: 2, 6: 2, 9: 2}

func root(n int) int { return Reduce(n, false) }

// Harmony scores two numbers 0..1.
func Harmony(a, b int) float64 {
	if triad[root(a)] == triad[root(b)] {
		return 1
	}
	return 0.5
}

// Weights of each number in the overall score.
var weights = []struct {
	name string
	w    float64
	get  func(Numbers) int
}{
	{"LIFE_PATH", 0.4, func(n Numbers) int { return n.LifePath }},
	{"DESTINY", 0.25, func(n Numbers) int { return n.Destiny }},
	{"SOUL_URGE", 0.25, func(n Numbers) int { return n.SoulUrge }},
	{"BIRTH_NUMBER", 0.1, func(n Numbers) int { return n.BirthNumber }},
}

// Pair is one compared number.
type Pair struct {
	Number  string  `json:"number"`
	A       int     `json:"a"`
	B       int     `json:"b"`
	Harmony float64 `json:"harmony"`
	Weight  float64 `json:"weight"`
}

// Comparison is the harmony of two profiles in one system.
type Comparison struct {
	System System `json:"system"`
	Score  int    `json:"score"` // 0–100
	Pairs  []Pair `json:"pairs"`
}

// Compare scores two profiles in a system.
func Compare(a, b Profile, s System) Comparison {
	na, nb := a.For(s), b.For(s)
	c := Comparison{System: s}
	total := 0.0
	for _, w := range weights {
		h := Harmony(w.get(na), w.get(nb))
		total += h * w.w
		c.Pairs = append(c.Pairs, Pair{Number: w.name, A: w.get(na), B: w.get(nb), Harmony: h, Weight: w.w})
	}
	c.Score = int(math.Round(total * 100))
	return c
}

// ParseSystem validates a system name ("" means Pythagorean).
func ParseSystem(s string) (System, error) {
	switch System(strings.ToUpper(strings.TrimSpace(s))) {
	case "", Pythagorean:
		return Pythagorean, nil
	case Chaldean:
		return Chaldean, nil
	}
	return "", fmt.Errorf("numerology system must be PYTHAGOREAN or CHALDEAN")
}
