import Foundation

/// Public facts about a person that appear next to their posts.
struct MatchFacts: Hashable, Sendable {
    let age: Int
    let city: String
    let job: String
    let community: String
    /// Birth star (nakshatra / nekath).
    let star: String
    /// Moon sign.
    let rasi: String
    let lifePath: Int

    var summary: String { "\(age) · \(city) · \(job)" }
    var isTamil: Bool { community.contains("Tamil") }
}

/// The current user's own chart, as worked out by the backend.
struct MyChart: Hashable, Sendable {
    /// Birth star (nakath / nakshatram).
    var star: String
    /// Moon sign.
    var rasi: String
    var lifePath: Int
    /// Sinhala. Comes after launch: only in the sample data.
    var porondam: PorondamChart?
    /// Tamil, by the traditional Vakya tables. Not in the sample data.
    var vakya: TamilChart? = nil
    /// Tamil, thirukanitham.
    var tamil: TamilChart
    var western: WesternChart
    var numerology: NumerologyChart
}

/// The twelve signs, in zodiac order from Aries.
///
/// Charts are drawn in the square South Indian layout, where each sign has a
/// fixed cell: Pisces in the top-left corner, then clockwise.
enum ZodiacSign: Int, CaseIterable, Sendable {
    case aries, taurus, gemini, cancer, leo, virgo, libra, scorpio, sagittarius, capricorn, aquarius, pisces

    /// Sinhala name (Lagna, Rashi).
    var sinhala: String {
        ["Mesha", "Vrishabha", "Mithuna", "Kataka", "Simha", "Kanya",
         "Thula", "Vrischika", "Dhanu", "Makara", "Kumbha", "Meena"][rawValue]
    }

    /// Tamil name (Rasi).
    var tamil: String {
        ["Mesham", "Rishabam", "Mithunam", "Katakam", "Simmam", "Kanni",
         "Thulam", "Viruchigam", "Dhanusu", "Magaram", "Kumbam", "Meenam"][rawValue]
    }

    var tamilShort: String {
        ["Mesh", "Rish", "Mith", "Kark", "Simh", "Kany", "Thul", "Vris", "Dhan", "Maka", "Kumb", "Meen"][rawValue]
    }

    var english: String {
        ["Aries", "Taurus", "Gemini", "Cancer", "Leo", "Virgo",
         "Libra", "Scorpio", "Sagittarius", "Capricorn", "Aquarius", "Pisces"][rawValue]
    }

    var englishShort: String { String(english.prefix(3)) }

    /// Number of signs from `self` to `other`, counting `self` as 1.
    func house(of other: ZodiacSign) -> Int { (other.rawValue - rawValue + 12) % 12 + 1 }
}

/// Planets in each sign of one chart. Planet names are the short forms
/// astrologers write in the boxes (Su, Mo, Ma…).
struct SignChart: Hashable, Sendable {
    var ascendant: ZodiacSign
    var planets: [ZodiacSign: [String]]

    func planets(in sign: ZodiacSign) -> [String] { planets[sign] ?? [] }
}

/// Sinhala horoscope (porondam), sidereal.
struct PorondamChart: Hashable, Sendable {
    var nakath: String
    var lagna: ZodiacSign
    var ganaya: String
    var chart: SignChart
    /// Yoni, nadi, vriksha, pakshi: the attributes porondam compares.
    var attributes: [(name: String, value: String)]

    static func == (l: Self, r: Self) -> Bool { l.nakath == r.nakath && l.chart == r.chart }
    func hash(into h: inout Hasher) { h.combine(nakath); h.combine(chart) }
}

/// Tamil horoscope (thirukanitham or vakya), sidereal: rasi (D1) and navamsam (D9).
struct TamilChart: Hashable, Sendable {
    var nakshatram: String
    var padam: Int
    var rasi: ZodiacSign
    var dosham: String
    var rasiChart: SignChart
    var navamsam: SignChart
    /// Current dasa and the time left in it, such as "Chandra dasa · 4y 2m 18d".
    var dasa: String?
}

/// Western natal chart, tropical, whole-sign houses.
struct WesternChart: Hashable, Sendable {
    var sun: ZodiacSign
    var moon: ZodiacSign
    var rising: ZodiacSign
    var chart: SignChart
    var attributes: [(name: String, value: String)]

    static func == (l: Self, r: Self) -> Bool { l.sun == r.sun && l.moon == r.moon && l.chart == r.chart }
    func hash(into h: inout Hasher) { h.combine(sun); h.combine(chart) }
}

/// Pythagorean numerology, from the date of birth and the name at birth.
struct NumerologyChart: Hashable, Sendable {
    var lifePath: Int
    var destiny: Int
    var soulUrge: Int

    var title: String {
        let a = Numerology.trait(lifePath), b = Numerology.trait(soulUrge)
        return a == b ? a : "\(a) & \(b)"
    }

    var bestMatches: [Int] { Numerology.bestMatches(lifePath) }
}

/// A system someone reads their horoscope with. Me › Horoscope shows a
/// section for each one they pick.
enum HoroscopeSystem: String, CaseIterable, Identifiable, Sendable {
    case porondam, vakya, thirukanitham, astrology, numerology

    static let sample: [Self] = [.porondam, .thirukanitham, .astrology, .numerology]
    /// What the server works out.
    static let live: [Self] = [.vakya, .thirukanitham, .astrology, .numerology]

    var id: String { rawValue }

    var name: String { tr(word: rawValue.capitalized) }

    var detail: String {
        switch self {
        case .porondam: tr("Sinhala")
        case .vakya: tr("Tamil, traditional tables")
        case .thirukanitham: tr("Tamil")
        case .astrology: tr("English")
        case .numerology: tr("Life path")
        }
    }
}

/// Compatibility between the current user and another person.
struct MatchReport: Hashable, Sendable {
    struct Factor: Hashable, Sendable {
        let name: String
        let meaning: String
    }

    let facts: MatchFacts
    /// Overall score, 0–100.
    let percent: Int
    /// Sinhala porondam: ten factors, 0–2 points each (out of 20).
    let porondam: [(factor: Factor, points: Int)]
    /// Tamil porutham: ten factors, each matched or not (out of 10).
    let porutham: [(factor: Factor, matched: Bool)]
    let myLifePath: Int
    let theirLifePath: Int
    /// Numerology harmony, out of 10.
    let numerologyScore: Int
    let numerologyText: String
    /// Rajju not matched: families usually check with an astrologer.
    let rajjuFails: Bool

    var porondamTotal: Int { porondam.reduce(0) { $0 + $1.points } }
    var poruthamTotal: Int { porutham.filter(\.matched).count }

    var label: String {
        switch percent {
        case 85...: "Excellent match"
        case 75...: "Strong match"
        case 65...: "Good match"
        default: "Fair match"
        }
    }

    var numerologyLabel: String {
        switch numerologyScore {
        case 8...: "Very compatible numbers"
        case 6...: "Compatible numbers"
        default: "Numbers that take effort"
        }
    }

    static func == (l: MatchReport, r: MatchReport) -> Bool {
        l.facts == r.facts && l.percent == r.percent && l.myLifePath == r.myLifePath
    }

    func hash(into h: inout Hasher) {
        h.combine(facts)
        h.combine(percent)
        h.combine(myLifePath)
    }
}

enum Numerology {
    /// Life path number: digits of the date of birth added until one digit
    /// remains. The backend's numerology engine is the source of truth; this
    /// is for showing the number while the user types.
    static func lifePath(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let digits = String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            .compactMap { $0.wholeNumberValue }
        return digitRoot(digits.reduce(0, +))
    }

    static let traits = [
        1: "Leader", 2: "Peacemaker", 3: "Creative", 4: "Builder", 5: "Free spirit",
        6: "Nurturer", 7: "Seeker", 8: "Achiever", 9: "Humanitarian",
    ]

    static func trait(_ n: Int) -> String { tr(word: traits[digitRoot(n)] ?? "Seeker") }

    /// 11, 22 and 33 are kept as they are in charts; here they count as 2, 4 and 6.
    static func single(_ n: Int) -> Int { digitRoot(n) }

    /// Destiny (expression) number: every letter of the name at birth.
    static func destiny(_ name: String) -> Int { digitRoot(letters(name).reduce(0, +)) }

    /// Soul urge number: the vowels of the name at birth.
    static func soulUrge(_ name: String) -> Int {
        digitRoot(letters(name.filter { "AEIOUaeiou".contains($0) }).reduce(0, +))
    }

    /// Numbers that traditionally go well together: 1·5·7, 2·4·8 and 3·6·9.
    static func bestMatches(_ n: Int) -> [Int] {
        [[1, 5, 7], [2, 4, 8], [3, 6, 9]].first { $0.contains(digitRoot(n)) } ?? [n]
    }

    /// Pythagorean letter values: A=1 … I=9, J=1 …
    private static func letters(_ name: String) -> [Int] {
        name.uppercased().compactMap { ch in
            guard let a = ch.asciiValue, (65...90).contains(a) else { return nil }
            return Int(a - 65) % 9 + 1
        }
    }

    private static func digitRoot(_ n: Int) -> Int {
        var n = n
        while n > 9 { n = String(n).compactMap(\.wholeNumberValue).reduce(0, +) }
        return n == 0 ? 7 : n
    }
}
