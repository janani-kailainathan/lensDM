// Package vedic builds the sidereal chart shared by the Vakya and
// Thirukanitham engines and evaluates the Tamil 10-porutham match and Papa
// Samyam (dosha balance) on it. Engines differ only in how they compute
// longitudes; everything here is common so both systems are judged by the
// same rules.
package vedic

// Nakshatra names, 1-based (index 0 unused).
var NakshatraNames = [28]string{"",
	"Ashwini", "Bharani", "Krittika", "Rohini", "Mrigashira", "Ardra", "Punarvasu",
	"Pushya", "Ashlesha", "Magha", "Purva Phalguni", "Uttara Phalguni", "Hasta",
	"Chitra", "Swati", "Vishakha", "Anuradha", "Jyeshtha", "Mula", "Purva Ashadha",
	"Uttara Ashadha", "Shravana", "Dhanishta", "Shatabhisha", "Purva Bhadrapada",
	"Uttara Bhadrapada", "Revati",
}

// RasiNames are the sidereal signs, 1-based.
var RasiNames = [13]string{"",
	"Mesha", "Rishabha", "Mithuna", "Kataka", "Simha", "Kanni",
	"Thula", "Vrischika", "Dhanus", "Makara", "Kumbha", "Meena",
}

// Planet identifiers used in charts.
type Planet string

const (
	Sun     Planet = "SUN"
	Moon    Planet = "MOON"
	Mars    Planet = "MARS"
	Mercury Planet = "MERCURY"
	Jupiter Planet = "JUPITER"
	Venus   Planet = "VENUS"
	Saturn  Planet = "SATURN"
	Rahu    Planet = "RAHU"
	Ketu    Planet = "KETU"
)

// Grahas is the fixed order of the nine grahas in a chart.
var Grahas = [9]Planet{Sun, Moon, Mars, Mercury, Jupiter, Venus, Saturn, Rahu, Ketu}

// rasiLord gives the ruling planet of each sign (1-based).
var rasiLord = [13]Planet{"", Mars, Venus, Mercury, Moon, Sun, Mercury, Venus, Mars, Jupiter, Saturn, Saturn, Jupiter}

type gana int

const (
	deva gana = iota
	manushya
	rakshasa
)

var ganaNames = [3]string{"Deva", "Manushya", "Rakshasa"}

var nakshatraGana = [28]gana{0,
	deva, manushya, rakshasa, manushya, deva, manushya, deva, deva, rakshasa,
	rakshasa, manushya, manushya, deva, rakshasa, deva, rakshasa, deva, rakshasa,
	rakshasa, manushya, manushya, deva, rakshasa, rakshasa, manushya, manushya, deva,
}

// Yoni animals per nakshatra and the seven enemy pairs.
var nakshatraYoni = [28]string{"",
	"Horse", "Elephant", "Sheep", "Serpent", "Serpent", "Dog", "Cat", "Sheep", "Cat",
	"Rat", "Rat", "Cow", "Buffalo", "Tiger", "Buffalo", "Tiger", "Deer", "Deer",
	"Dog", "Monkey", "Mongoose", "Monkey", "Lion", "Horse", "Lion", "Cow", "Elephant",
}

var yoniEnemies = map[string]string{
	"Horse": "Buffalo", "Buffalo": "Horse",
	"Elephant": "Lion", "Lion": "Elephant",
	"Sheep": "Monkey", "Monkey": "Sheep",
	"Serpent": "Mongoose", "Mongoose": "Serpent",
	"Dog": "Deer", "Deer": "Dog",
	"Cat": "Rat", "Rat": "Cat",
	"Cow": "Tiger", "Tiger": "Cow",
}

// Rajju groups: the same rajju for both partners is the classic dealbreaker.
var rajjuNames = [5]string{"Pada (feet)", "Kati (waist)", "Nabhi (navel)", "Kantha (neck)", "Siro (head)"}

var nakshatraRajju = [28]int{0,
	0, 1, 2, 3, 4, 3, 2, 1, 0, // 1-9
	0, 1, 2, 3, 4, 3, 2, 1, 0, // 10-18
	0, 1, 2, 3, 4, 3, 2, 1, 0, // 19-27
}

// Vedhai (mutual affliction) pairs; Mrigashira, Chitra and Dhanishta afflict
// each other.
var vedhaiPairs = [][2]int{
	{1, 18}, {2, 17}, {3, 16}, {4, 15}, {6, 22}, {7, 21}, {8, 20}, {9, 19},
	{10, 27}, {11, 26}, {12, 25}, {13, 24}, {5, 14}, {5, 23}, {14, 23},
}

// vasya lists, for the bride's rasi, the rasis that are "vasya" (attracted).
var vasya = [13][]int{nil,
	{5, 8},  // Mesha: Simha, Vrischika
	{4, 7},  // Rishabha: Kataka, Thula
	{6},     // Mithuna: Kanni
	{8, 9},  // Kataka: Vrischika, Dhanus
	{7},     // Simha: Thula
	{12, 3}, // Kanni: Meena, Mithuna
	{10, 6}, // Thula: Makara, Kanni
	{4},     // Vrischika: Kataka
	{12},    // Dhanus: Meena
	{1, 11}, // Makara: Mesha, Kumbha
	{1},     // Kumbha: Mesha
	{10},    // Meena: Makara
}

type relation int

const (
	enemy relation = iota - 1
	neutral
	friend
)

// naturalRelation[a][b] is how planet a regards planet b (Parashara).
var naturalRelation = map[Planet]map[Planet]relation{
	Sun:     {Moon: friend, Mars: friend, Jupiter: friend, Mercury: neutral, Venus: enemy, Saturn: enemy},
	Moon:    {Sun: friend, Mercury: friend, Mars: neutral, Jupiter: neutral, Venus: neutral, Saturn: neutral},
	Mars:    {Sun: friend, Moon: friend, Jupiter: friend, Venus: neutral, Saturn: neutral, Mercury: enemy},
	Mercury: {Sun: friend, Venus: friend, Mars: neutral, Jupiter: neutral, Saturn: neutral, Moon: enemy},
	Jupiter: {Sun: friend, Moon: friend, Mars: friend, Saturn: neutral, Mercury: enemy, Venus: enemy},
	Venus:   {Mercury: friend, Saturn: friend, Mars: neutral, Jupiter: neutral, Sun: enemy, Moon: enemy},
	Saturn:  {Mercury: friend, Venus: friend, Jupiter: neutral, Sun: enemy, Moon: enemy, Mars: enemy},
}
