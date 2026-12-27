import Foundation

/// A link to a profile or post. On the website it names nobody; people in the
/// app see what they may see.
enum SharedLink: Hashable {
    case profile(String), post(String)

    var url: URL {
        switch self {
        case let .profile(id): AppConfig.websiteURL.appending(path: "u/\(id)")
        case let .post(id): AppConfig.websiteURL.appending(path: "p/\(id)")
        }
    }

    /// From the website, https://lensdm.com/p/…, or its button, lensdm://p/…
    init?(_ url: URL) {
        var parts = url.pathComponents.filter { $0 != "/" }
        if url.scheme?.lowercased() == "lensdm" {
            parts.insert(url.host() ?? "", at: 0)
        } else if url.host() != AppConfig.websiteURL.host() {
            return nil
        }
        guard parts.count == 2, let id = UUID(uuidString: parts[1])?.uuidString.lowercased() else { return nil }
        switch parts[0] {
        case "u": self = .profile(id)
        case "p": self = .post(id)
        default: return nil
        }
    }
}
