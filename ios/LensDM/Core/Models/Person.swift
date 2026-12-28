import Foundation

/// Someone else's profile from the server.
struct Person {
    var creator: Creator
    /// Age, city and job.
    let summary: String
    /// Only what they filled in.
    let facts: [(name: String, value: String)]
    let photos: [URL]
    var postCount: Int
    let interests: InterestNumbers
    /// The user doesn't want their posts in the feed.
    let isMuted: Bool
}

/// Why someone is reported. The server knows them by these names.
enum ReportReason: String, CaseIterable, Identifiable, Sendable {
    case impersonation, inappropriate, harassment, scam, underage, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .impersonation: tr("Fake profile, or someone else's photos")
        case .inappropriate: tr("Nudity or offensive content")
        case .harassment: tr("Harassment or threats")
        case .scam: tr("Scam or asking for money")
        case .underage: tr("Under 18")
        case .other: tr("Something else")
        }
    }
}

/// Interests received and sent, and matches. How many, never who.
struct InterestNumbers: Hashable, Sendable {
    let received, sent, matches: Int
}
