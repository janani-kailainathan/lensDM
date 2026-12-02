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
    var star: String
    var rasi: String
    var lifePath: Int
}

/// Which compatibility system someone uses.
enum MatchingStyle: String, CaseIterable, Identifiable, Sendable {
    case porondam, porutham, both
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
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
        var n = digits.reduce(0, +)
        while n > 9 { n = String(n).compactMap(\.wholeNumberValue).reduce(0, +) }
        return n == 0 ? 7 : n
    }

    static let traits = [
        1: "Leader", 2: "Peacemaker", 3: "Creative", 4: "Builder", 5: "Free spirit",
        6: "Nurturer", 7: "Seeker", 8: "Achiever", 9: "Humanitarian",
    ]

    static func trait(_ n: Int) -> String { traits[n] ?? "Seeker" }
}
