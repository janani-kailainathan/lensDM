import Foundation

/// A real conversation: one for every match.
struct ChatThread: Identifiable {
    let id: String
    var person: Creator
    var last: ChatEntry?
    var unread: Int
    /// They have read everything up to here.
    var theirReadAt: Date?
    /// When they last had the app open. Nil if one of the two hides it.
    var activeAt: Date?
    var updatedAt: Date
}

/// A message of a real conversation.
struct ChatEntry: Identifiable, Equatable {
    enum State: Equatable {
        case sending, sent
        /// Offline ones are sent again when the connection is back.
        case failed(offline: Bool)
    }

    /// Stays the same from writing it to having it from the server.
    let id: String
    /// Chosen by the sender's app. Sending it twice makes one message.
    let clientID: String
    /// Nil until the server has it.
    var serverID: String?
    let fromMe: Bool
    let text: String
    let isPhoto: Bool
    /// Works for a few minutes.
    var photoURL: URL?
    /// The user's own photo while it is being sent.
    var jpeg: Data?
    var liked: Bool
    var sentAt: Date
    var state: State

    var preview: String { text.isEmpty && isPhoto ? tr("Photo") : text }
}

enum ServerTime {
    /// Such as 2026-12-25T19:38:14.423176Z, with 0 to 9 decimals.
    static func date(_ text: String) -> Date? {
        let parts = text.dropLast(text.hasSuffix("Z") ? 1 : 0).split(separator: ".")
        guard let whole = parts.first, let date = try? Date(whole + "Z", strategy: .iso8601) else { return nil }
        return date + (parts.count > 1 ? Double("0." + parts[1]) ?? 0 : 0)
    }
}
