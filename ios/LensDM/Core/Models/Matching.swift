import Foundation

/// Someone who said yes, on the server.
struct MatchedPerson: Identifiable {
    let id: String
    let conversationID: String
    let person: Creator
    /// Age, city and job.
    let summary: String
}

/// Someone real in Discover.
struct FoundPerson: Identifiable {
    var id: String { person.profileID ?? person.id }
    let person: Creator
    /// Age and city.
    let place: String
}

/// Narrows down the people in Discover.
struct PeopleFilter: Equatable {
    enum Ages: CaseIterable {
        case early, mid, late, over
        var range: ClosedRange<Int> {
            switch self {
            case .early: 18...24
            case .mid: 25...29
            case .late: 30...34
            case .over: 35...100
            }
        }
        var label: String { self == .over ? "35+" : "\(range.lowerBound)–\(range.upperBound)" }
    }

    var query = ""
    var ages: Ages?
    var city: String?
    var community: String?
}

/// A real person who fits the user's preferences.
struct BestFit: Identifiable {
    var id: String { person.id }
    let person: Creator
    /// Age, city and job.
    let summary: String
    let compatibility: Compatibility
}

/// How a real person fits, system by system. There is no overall score:
/// the systems can't be compared with each other.
struct Compatibility {
    struct Result: Identifiable {
        var id: HoroscopeSystem { system }
        let system: HoroscopeSystem
        let score: Double
        let maxScore: Double
        let verdict: Verdict
        /// The ten poruthams; empty for the other systems.
        let factors: [Factor]
        /// What families usually want settled first.
        let warnings: [String]
        /// This system can't judge the two.
        let isUnsupported: Bool

        var points: String { score.formatted(.number.precision(.fractionLength(0...1))) }
        var scoreText: String { "\(points)/\(Int(maxScore))" }
        var fraction: Double { maxScore > 0 ? score / maxScore : 0 }
    }

    struct Factor: Identifiable {
        enum Grade: String { case good = "UTTAMAM", medium = "MADHYAMAM", none = "ADHAMAM" }
        var id: String { key }
        let key: String
        let grade: Grade

        var name: String { Self.texts[key].map { tr(word: $0.name) } ?? key.replacingOccurrences(of: "_", with: " ").capitalized }
        var meaning: String { Self.texts[key].map { tr(word: $0.meaning) } ?? "" }

        private static let texts: [String: (name: String, meaning: String)] = [
            "DINA": ("Dina", "Health and daily life"), "GANA": ("Gana", "Temperament"),
            "MAHENDRA": ("Mahendra", "Children and wealth"), "STREE_DEERGHA": ("Stree Deergham", "Wellbeing of the bride"),
            "YONI": ("Yoni", "Physical harmony"), "RASI": ("Rasi", "Moon signs"),
            "RASI_ADHIPATHI": ("Rasi Athipathi", "Lords of the moon signs"), "VASYA": ("Vasya", "Mutual attraction"),
            "RAJJU": ("Rajju", "Long married life"), "VEDHAI": ("Vedhai", "Free from affliction"),
        ]
    }

    enum Verdict: String {
        case good = "RECOMMENDED", fair = "ACCEPTABLE", weak = "NOT_RECOMMENDED", consult = "CONSULT_ASTROLOGER"
        var label: String {
            switch self {
            case .good: tr("Good match")
            case .fair: tr("Fair match")
            case .weak: tr("Weak match")
            case .consult: tr("Ask an astrologer")
            }
        }
    }

    let results: [Result]

    /// The one to show where there is room for one score: the first system
    /// that can compare the two.
    var main: Result? { results.first { !$0.isUnsupported } }

    static func warning(_ rule: String) -> String {
        switch rule {
        case "RAJJU": tr("Rajju doesn't match.")
        case "VEDHAI": tr("Vedhai doesn't match.")
        case "PAPA_SAMYAM": tr("Papa Samyam is not balanced.")
        case "SEVVAI_DOSHA": tr("Only one of you has Sevvai dosham.")
        default: tr("Fewer poruthams match than you asked for.")
        }
    }
}
