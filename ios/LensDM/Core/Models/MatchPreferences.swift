import Foundation

/// Who someone hopes to meet, besides bride or groom. The server marks the
/// people who fit; nobody is hidden.
struct MatchPreferences: Hashable, Sendable {
    static let ages = 18...99

    var minAge = ages.lowerBound
    var maxAge = ages.upperBound
    /// Empty means any.
    var communities: [String] = []

    /// For the row in Settings.
    var summary: String {
        let age = switch (minAge > Self.ages.lowerBound, maxAge < Self.ages.upperBound) {
        case (true, true): minAge == maxAge ? "\(minAge)" : "\(minAge)–\(maxAge)"
        case (true, false): tr("\(minAge) or older")
        case (false, true): tr("Up to \(maxAge)")
        case (false, false): tr("Any age")
        }
        return communities.isEmpty ? age : age + ", " + (communities.count == 1 ? tr(word: communities[0]) : tr("\(communities.count) communities"))
    }

    mutating func toggle(_ community: String) {
        if let i = communities.firstIndex(of: community) { communities.remove(at: i) } else { communities.append(community) }
    }
}
