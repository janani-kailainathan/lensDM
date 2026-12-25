import Foundation
import Observation

@Observable
final class InboxModel {
    private let services: AppServices

    private(set) var activity: [ActivityItem] = []
    private(set) var conversations: [Conversation] = []
    private(set) var interests: [Interest] = []
    /// True until activity and chats first arrive.
    private(set) var isLoading = true
    var activitySeen = false
    /// Activity rows whose Follow back button was tapped.
    var accepted: Set<String> = []
    /// Conversation currently waiting for a reply.
    private(set) var typingIn: String?

    init(services: AppServices) {
        self.services = services
    }

    // Real accounts
    private(set) var matches: [MatchedPerson] = []
    /// Why nothing could be loaded.
    private(set) var problem: String?
    /// Changes when someone signs out or a request is answered, so an older
    /// answer from the server doesn't undo it.
    private var version = 0

    private func loadLive(_ social: LiveSocialService) async {
        version += 1
        let mine = version
        do {
            async let received = social.pendingRequests(.received)
            async let sent = social.pendingRequests(.sent)
            async let matched = social.matches()
            let new = try await (received + sent, matched)
            guard mine == version else { return }
            (interests, matches) = new
            problem = nil
        } catch is CancellationError { return
        } catch {
            guard mine == version else { return }
            if isLoading || problem != nil { problem = error.localizedDescription }
        }
        isLoading = false
    }

    func match(with creator: Creator) -> MatchedPerson? { matches.first { $0.person.handle == creator.handle } }

    func add(_ interest: Interest) {
        version += 1
        interests.insert(interest, at: 0)
    }

    func remove(_ interest: Interest) {
        version += 1
        interests.removeAll { $0.id == interest.id }
    }

    func add(_ match: MatchedPerson) {
        version += 1
        interests.removeAll { $0.person.handle == match.person.handle }
        matches.insert(match, at: 0)
    }

    /// After an unmatch or a block.
    func remove(_ creator: Creator) {
        version += 1
        interests.removeAll { $0.person.handle == creator.handle }
        matches.removeAll { $0.person.handle == creator.handle }
    }

    /// Forgets everything of the person who signed out.
    func reset() {
        version += 1
        (interests, matches, problem, isLoading) = ([], [], nil, true)
    }

    func load() async {
        if let social = services.social { return await loadLive(social) }
        interests = (try? await services.inbox.interests()) ?? []
        activity = (try? await services.inbox.activity()) ?? []
        conversations = (try? await services.inbox.conversations()) ?? []
        isLoading = false
    }

    var unreadCount: Int { conversations.filter(\.unread).count }
    /// Received interests waiting for an answer.
    var pendingInterests: [Interest] { interests.filter { $0.direction == .received && $0.status == .pending } }
    var acceptedInterests: [Interest] { interests.filter { $0.status == .accepted } }
    var sentPending: [Interest] { interests.filter { $0.direction == .sent && $0.status == .pending } }
    /// What the Inbox tab badge counts: unread chats and interests to answer.
    var badgeCount: Int { unreadCount + pendingInterests.count }

    // MARK: Interests

    func sentInterest(to creator: Creator) -> Interest? {
        interests.first { $0.direction == .sent && $0.person.handle == creator.handle && $0.status != .declined }
    }

    func interest(with creator: Creator) -> Interest? {
        interests.first { $0.person.handle == creator.handle && $0.status != .declined }
    }

    func send(to creator: Creator, note: String) async {
        guard interest(with: creator) == nil,
              let sent = try? await services.inbox.sendInterest(to: creator, note: note) else { return }
        interests.insert(sent, at: 0)
    }

    func withdraw(from creator: Creator) async {
        guard let sent = sentInterest(to: creator), sent.status == .pending else { return }
        try? await services.inbox.withdraw(sent)
        interests.removeAll { $0.id == sent.id }
    }

    /// Accepts or declines a received interest. Accepting opens a chat with
    /// that person and returns its id.
    @discardableResult
    func respond(to interest: Interest, accept: Bool) async -> String? {
        guard let updated = try? await services.inbox.respond(to: interest, accept: accept),
              let i = interests.firstIndex(where: { $0.id == interest.id }) else { return nil }
        interests[i] = updated
        guard accept else { return nil }
        return openChat(with: interest.person)
    }

    /// The chat with someone, created if it doesn't exist yet.
    func openChat(with person: Creator) -> String {
        let id = "chat-\(person.handle)"
        if conversation(id) == nil {
            conversations.insert(Conversation(id: id, name: person.name, time: "now", unread: false, messages: []), at: 0)
        }
        return id
    }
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
        let now = Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        conversations[c].messages.append(ChatMessage(id: UUID().uuidString, fromMe: true, text: t, time: now))
        conversations[c].time = now
        typingIn = id
        let reply = try? await services.inbox.send(t, in: conversations[c])
        if typingIn == id { typingIn = nil }
        if let reply, let c = conversations.firstIndex(where: { $0.id == id }) {
            conversations[c].messages.append(reply)
        }
    }

    func stopTyping() { typingIn = nil }
}
