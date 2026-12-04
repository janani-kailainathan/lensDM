import Foundation

struct ActivityItem: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case follow, like, comment, remix }
    let id: String
    let name: String
    let text: String
    let time: String
    let kind: Kind

    var initial: String { String(name.prefix(1)) }
    /// Follows and interests get a button; the rest show the post thumbnail.
    var hasAction: Bool { kind == .follow }
}

struct ChatMessage: Identifiable, Hashable, Sendable {
    let id: String
    let fromMe: Bool
    /// Sender's name in group chats.
    var sender: String?
    let text: String
    var isVideo = false
    var liked = false
}

struct Conversation: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    var time: String
    var unread: Bool
    var isGroup = false
    var messages: [ChatMessage]

    var preview: String {
        guard let last = messages.last else { return "" }
        if last.fromMe { return "You: \(last.text)" }
        if let s = last.sender { return "\(s): \(last.text)" }
        return last.text
    }
}

struct AssistantMessage: Identifiable, Hashable, Sendable {
    let id: String
    let mine: Bool
    let text: String
}

/// A marriage interest: sent → accepted → chat unlocked.
struct Interest: Identifiable, Hashable, Sendable {
    enum Direction: Sendable { case received, sent }
    enum Status: Sendable { case pending, accepted, declined }

    let id: String
    let person: Creator
    let direction: Direction
    var status: Status
    /// Short compatibility note, e.g. "19/20 porondam".
    let note: String
    let time: String
}
