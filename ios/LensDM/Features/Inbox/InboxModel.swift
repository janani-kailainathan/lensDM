import Foundation
import Observation

@Observable
final class InboxModel {
    private let services: AppServices

    private(set) var activity: [ActivityItem] = []
    private(set) var conversations: [Conversation] = []
    var activitySeen = false
    /// Activity rows whose button was tapped (Follow back / Accept).
    var accepted: Set<String> = []
    /// Conversation currently waiting for a reply.
    private(set) var typingIn: String?

    init(services: AppServices) {
        self.services = services
    }

    func load() async {
        activity = (try? await services.inbox.activity()) ?? []
        conversations = (try? await services.inbox.conversations()) ?? []
    }

    var unreadCount: Int { conversations.filter(\.unread).count }
    var newActivityCount: Int { activitySeen ? 0 : activity.count }

    func conversation(_ id: String) -> Conversation? {
        conversations.first { $0.id == id }
    }

    func markRead(_ id: String) {
        guard let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].unread = false
    }

    func toggleLike(_ message: ChatMessage, in id: String) {
        guard let c = conversations.firstIndex(where: { $0.id == id }),
              let m = conversations[c].messages.firstIndex(where: { $0.id == message.id }) else { return }
        conversations[c].messages[m].liked.toggle()
    }

    func send(_ text: String, in id: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let c = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[c].messages.append(ChatMessage(id: UUID().uuidString, fromMe: true, text: t))
        conversations[c].time = "now"
        typingIn = id
        let reply = try? await services.inbox.send(t, in: conversations[c])
        if typingIn == id { typingIn = nil }
        if let reply, let c = conversations.firstIndex(where: { $0.id == id }) {
            conversations[c].messages.append(reply)
        }
    }

    func stopTyping() { typingIn = nil }
}
