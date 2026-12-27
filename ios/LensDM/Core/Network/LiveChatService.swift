import Foundation

/// Conversations, messages and the live connection, on the backend.
final class LiveChatService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    struct Page {
        /// Oldest first.
        let entries: [ChatEntry]
        /// For older messages; nil at the beginning of the conversation.
        let older: String?
    }

    func threads(myID: String) async throws -> [ChatThread] {
        var all: [ChatThread] = [], query: [URLQueryItem] = []
        while true {
            let page: ThreadsData = try await api.get("conversations", query: query)
            all += (page.conversations ?? []).map { $0.thread(myID) }
            guard let next = page.nextCursor else { return all }
            query = [URLQueryItem(name: "cursor", value: next)]
        }
    }

    func messages(in threadID: String, before cursor: String? = nil, myID: String) async throws -> Page {
        let page: MessagesData = try await api.get("conversations/\(threadID)/messages",
                                                   query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
        return Page(entries: (page.messages ?? []).reversed().map { $0.entry(myID) }, older: page.nextCursor)
    }

    func message(_ id: String, myID: String) async throws -> ChatEntry {
        let data: MessageData = try await api.get("messages/\(id)")
        return data.entry(myID)
    }

    func send(_ entry: ChatEntry, in threadID: String, myID: String) async throws -> ChatEntry {
        struct Input: Encodable { let clientId, body: String; let uploadId: String? }
        let upload: String? = if let jpeg = entry.jpeg { try await api.store(jpeg, for: "chat_photo", type: "image/jpeg") } else { nil }
        let data: MessageData = try await api.send("POST", "conversations/\(threadID)/messages",
                                                   Input(clientId: entry.clientID, body: entry.text, uploadId: upload))
        return data.entry(myID)
    }

    func markRead(_ messageID: String, in threadID: String) async throws {
        struct Input: Encodable { let messageId: String }
        try await api.send("PUT", "conversations/\(threadID)/read",
                           json: JSONSerialization.data(withJSONObject: ["message_id": messageID]))
    }

    func like(_ messageID: String, _ on: Bool) async throws {
        try await api.send(on ? "PUT" : "DELETE", "messages/\(messageID)/like")
    }

    // MARK: Live connection

    enum Event {
        case message(ChatEntry, thread: String)
        case read(thread: String, byMe: Bool, at: Date)
        case like(message: String, thread: String, on: Bool)
        case typing(thread: String)
        /// A request arrived.
        case interest
        /// A match began or ended.
        case matches
    }

    func connect() -> LiveConnection { LiveConnection(task: api.socket("live")) }

    fileprivate nonisolated struct Kind: Decodable, Sendable { let type: String }
    fileprivate nonisolated struct Payload<T: Decodable & Sendable>: Decodable, Sendable { let data: T }
    fileprivate nonisolated struct ReadData: Decodable, Sendable { let conversationId, profileId, readAt: String }
    fileprivate nonisolated struct LikeData: Decodable, Sendable { let conversationId, messageId: String; let liked: Bool }
    fileprivate nonisolated struct TypingData: Decodable, Sendable { let conversationId: String }

    // MARK: Answers

    private nonisolated struct ThreadsData: Decodable, Sendable {
        let conversations: [ThreadData]?
        let nextCursor: String?
    }

    private nonisolated struct MessagesData: Decodable, Sendable {
        let messages: [MessageData]?
        let nextCursor: String?
    }

    fileprivate nonisolated struct ThreadData: Decodable, Sendable {
        let id: String
        let person: LiveSocialService.CardData
        let lastMessage: MessageData?
        let unreadCount: Int
        let theirReadAt, activeAt: String?
        let updatedAt: String

        @MainActor func thread(_ myID: String) -> ChatThread {
            ChatThread(id: id, person: person.creator(), last: lastMessage?.entry(myID), unread: unreadCount,
                       theirReadAt: theirReadAt.flatMap(ServerTime.date), activeAt: activeAt.flatMap(ServerTime.date), updatedAt: ServerTime.date(updatedAt) ?? .now)
        }
    }

    fileprivate nonisolated struct MessageData: Decodable, Sendable {
        let id, conversationId, clientId, senderId, type, body, createdAt: String
        let photoUrl: URL?
        let liked: Bool

        @MainActor func entry(_ myID: String) -> ChatEntry {
            let mine = senderId == myID
            return ChatEntry(id: ChatEntry.id(clientId, mine: mine), clientID: clientId, serverID: id, fromMe: mine, text: body,
                             isPhoto: type == "photo", photoURL: photoUrl, liked: liked,
                             sentAt: ServerTime.date(createdAt) ?? .now, state: .sent)
        }
    }
}

extension ChatEntry {
    static func id(_ clientID: String, mine: Bool) -> String { (mine ? "me-" : "them-") + clientID }
}

/// One WebSocket. It ends with an error; the caller then connects again.
final class LiveConnection {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
        task.resume()
    }

    /// Returns when the server answered.
    func ping() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            // Once only: a connection that closes can call this again.
            nonisolated(unsafe) var pending: CheckedContinuation<Void, Error>? = done
            let lock = NSLock()
            task.sendPing { error in
                lock.lock()
                let answer = pending
                pending = nil
                lock.unlock()
                if let error { answer?.resume(throwing: error) } else { answer?.resume() }
            }
        }
    }

    /// Nil for something this version of the app doesn't know.
    func next(myID: String) async throws -> LiveChatService.Event? {
        let raw: Data = switch try await task.receive() {
        case let .string(text): Data(text.utf8)
        case let .data(data): data
        @unknown default: Data()
        }
        func read<T: Decodable & Sendable>(_: T.Type) -> T? { APIClient.decoded(LiveChatService.Payload<T>.self, raw)?.data }
        switch APIClient.decoded(LiveChatService.Kind.self, raw)?.type {
        case "message": return read(LiveChatService.MessageData.self).map { .message($0.entry(myID), thread: $0.conversationId) }
        case "read":
            return read(LiveChatService.ReadData.self).flatMap { d in
                ServerTime.date(d.readAt).map { .read(thread: d.conversationId, byMe: d.profileId == myID, at: $0) }
            }
        case "like": return read(LiveChatService.LikeData.self).map { .like(message: $0.messageId, thread: $0.conversationId, on: $0.liked) }
        case "typing": return read(LiveChatService.TypingData.self).map { .typing(thread: $0.conversationId) }
        case "interest": return .interest
        case "match", "match_ended": return .matches
        default: return nil
        }
    }

    func sendTyping(in threadID: String) {
        task.send(.string(#"{"type":"typing","conversation_id":"\#(threadID)"}"#)) { _ in }
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }
}
