import Observation
import UIKit

/// Real conversations, kept up to date over the live connection.
@Observable
final class ChatModel {
    @ObservationIgnored private let service: LiveChatService
    init(service: LiveChatService) { self.service = service }

    /// Newest first.
    private(set) var threads: [ChatThread] = []
    private(set) var isLoading = true
    /// Why nothing could be loaded.
    private(set) var problem: String?
    /// Oldest first, for conversations that were opened.
    private(set) var entries: [String: [ChatEntry]] = [:]
    /// Conversations in which the other person is typing.
    private(set) var typing: Set<String> = []
    /// Conversations with messages from before the first one here.
    private var older: [String: String] = [:]

    @ObservationIgnored private var myID = ""
    /// The conversation on the screen.
    @ObservationIgnored private var openID: String?
    @ObservationIgnored private(set) var isActive = false
    @ObservationIgnored private var connection: LiveConnection?
    @ObservationIgnored private var typingTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastTyping = Date.distantPast
    @ObservationIgnored private var sendingIn: Set<String> = []
    @ObservationIgnored private var loadingOlder: Set<String> = []
    @ObservationIgnored private var photos = NSCache<NSString, UIImage>()
    /// Chats the user ended on this device, by unmatching or blocking.
    @ObservationIgnored private(set) var endedByMe: Set<String> = []
    /// Changes when someone signs out, so late answers are dropped.
    @ObservationIgnored private var session = 0

    /// Set by AppModel.
    @ObservationIgnored var onError: (Error) -> Void = { _ in }
    @ObservationIgnored var onRequestsChanged: () async -> Void = {}
    @ObservationIgnored var onConnected: () async -> Void = {}

    var unreadThreads: Int { threads.filter { $0.unread > 0 }.count }
    func thread(_ id: String) -> ChatThread? { threads.first { $0.id == id } }
    func hasOlder(_ id: String) -> Bool { older[id] != nil }

    func reset() {
        session += 1
        connection?.close()
        (connection, isActive) = (nil, false)
        (threads, entries, older, typing, problem, isLoading) = ([], [:], [:], [], nil, true)
        (myID, openID) = ("", nil)
        sendingIn = []
        endedByMe = []
        loadingOlder = []
        photos.removeAllObjects()
    }

    /// After an unmatch or a block.
    func remove(_ person: Creator) {
        for thread in threads where thread.person.handle == person.handle {
            endedByMe.insert(thread.id)
            entries[thread.id] = nil
            older[thread.id] = nil
        }
        threads.removeAll { $0.person.handle == person.handle }
    }

    // MARK: Live

    /// Stays connected until cancelled, which happens in the background, or
    /// until the user signs out.
    func run(myID: String) async {
        let mine = session
        self.myID = myID
        isActive = true
        defer {
            if mine == session { // or it belongs to whoever signed in next
                isActive = false
                connection?.close()
                connection = nil
            }
        }
        if let openID { markRead(openID) }
        var failures = 0
        while !Task.isCancelled, mine == session {
            let live = service.connect()
            connection = live
            let heartbeat = Task { // closes a dead connection, which ends the wait below
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    if !Task.isCancelled { try? await Self.ping(live) }
                }
            }
            do {
                try await withTaskCancellationHandler {
                    try await Self.ping(live)
                    failures = 0
                    await catchUp()
                    while !Task.isCancelled {
                        if let event = try await live.next(myID: myID) { await handle(event) }
                    }
                } onCancel: {
                    Task { @MainActor in live.close() }
                }
            } catch {
                if failures == 0, !Task.isCancelled, mine == session { // maybe only this connection is refused
                    let requests = Task { await onRequestsChanged() }
                    await loadThreads()
                    await requests.value
                }
            }
            heartbeat.cancel()
            live.close()
            failures += 1
            let wait = min(30, pow(2, Double(min(failures, 5)) - 1)) * Double.random(in: 0.7...1.3)
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    /// Closes the connection if there is no answer in 10 seconds.
    private static func ping(_ live: LiveConnection) async throws {
        let limit = Task {
            try await Task.sleep(for: .seconds(10))
            live.close()
        }
        defer { limit.cancel() }
        try await live.ping()
    }

    /// Loads what was missed while not connected.
    private func catchUp() async {
        await onConnected()
        await loadThreads()
        await onRequestsChanged()
        if let openID { await loadNewest(openID) }
        for id in entries.keys {
            update(id) { list in
                for i in list.indices where list[i].state == .failed(offline: true) { list[i].state = .sending }
            }
            sendWaiting(in: id)
        }
    }

    private func handle(_ event: LiveChatService.Event) async {
        switch event {
        case let .message(entry, id):
            if !entry.fromMe { stopTyping(id) }
            if entries[id] != nil { merge([entry], into: id) }
            guard let i = threads.firstIndex(where: { $0.id == id }) else { return await loadThreads() }
            guard (threads[i].last?.sentAt ?? .distantPast) < entry.sentAt else { return }
            noteLast(entry, in: id)
            if !entry.fromMe, let i = threads.firstIndex(where: { $0.id == id }) {
                threads[i].unread += 1
                if isOnScreen(id) { markRead(id) }
            }
        case let .read(id, byMe, at):
            if byMe { return isOnScreen(id) ? () : await loadThreads() } // on another device
            guard let i = threads.firstIndex(where: { $0.id == id }) else { return }
            threads[i].theirReadAt = max(at, threads[i].theirReadAt ?? at)
        case let .like(message, id, on):
            update(id) { list in
                if let i = list.firstIndex(where: { $0.serverID == message }) { list[i].liked = on }
            }
        case let .typing(id):
            typing.insert(id)
            typingTasks[id]?.cancel()
            typingTasks[id] = Task {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { typing.remove(id) }
            }
        case .interest: await onRequestsChanged()
        case .matches:
            await onRequestsChanged()
            await loadThreads()
        }
    }

    private func stopTyping(_ id: String) {
        typingTasks[id]?.cancel()
        typing.remove(id)
    }

    // MARK: Loading

    func loadThreads() async {
        guard !myID.isEmpty else { return }
        let mine = session
        do {
            var new = try await service.threads(myID: myID)
            guard mine == session else { return }
            for i in new.indices where isOnScreen(new[i].id) { new[i].unread = 0 } // being marked as read
            threads = new
            problem = nil
        } catch is CancellationError { return
        } catch {
            guard mine == session else { return }
            if isLoading || problem != nil { problem = error.localizedDescription }
        }
        isLoading = false
    }

    private func loadNewest(_ id: String) async {
        let mine = session
        do {
            let page = try await service.messages(in: id, myID: myID)
            guard mine == session else { return }
            let known = Set((entries[id] ?? []).compactMap(\.serverID))
            let connects = page.entries.contains { $0.serverID.map(known.contains) ?? false }
            if known.isEmpty || !connects { // too much was missed: start again from the newest
                entries[id] = (entries[id] ?? []).filter { $0.serverID == nil }
                older[id] = page.older
            }
            merge(page.entries, into: id)
            if isOnScreen(id) { markRead(id) }
        } catch is CancellationError {
        } catch {
            if mine == session, entries[id] == nil { onError(error) }
        }
    }

    func loadOlder(_ id: String) async {
        guard let cursor = older[id], loadingOlder.insert(id).inserted else { return }
        defer { loadingOlder.remove(id) }
        let mine = session
        guard let page = try? await service.messages(in: id, before: cursor, myID: myID), mine == session, older[id] == cursor else { return }
        older[id] = page.older
        merge(page.entries, into: id)
    }

    private func update(_ id: String, _ change: (inout [ChatEntry]) -> Void) {
        guard var list = entries[id] else { return }
        change(&list)
        if list != entries[id] { entries[id] = list }
    }

    private func merge(_ new: [ChatEntry], into id: String) {
        var list = entries[id] ?? []
        for var entry in new {
            if let i = list.firstIndex(where: { $0.id == entry.id }) {
                entry.jpeg = list[i].jpeg
                list[i] = entry
            } else {
                list.append(entry)
            }
        }
        // What isn't sent yet stays at the end, in the order it was written.
        let sent = list.filter { $0.serverID != nil }.sorted { $0.sentAt < $1.sentAt }
        entries[id] = sent + list.filter { $0.serverID == nil }
    }

    private func noteLast(_ entry: ChatEntry, in id: String) {
        guard let i = threads.firstIndex(where: { $0.id == id }), (threads[i].last?.sentAt ?? .distantPast) < entry.sentAt else { return }
        threads[i].last = entry
        threads[i].updatedAt = entry.sentAt
        threads.sort { $0.updatedAt > $1.updatedAt }
    }

    // MARK: Reading

    func isOnScreen(_ id: String) -> Bool { isActive && openID == id }

    func open(_ id: String) async {
        openID = id
        if thread(id) == nil { await loadThreads() }
        await loadNewest(id)
    }

    func close(_ id: String) {
        if openID == id { openID = nil }
    }

    private func markRead(_ id: String) {
        guard let i = threads.firstIndex(where: { $0.id == id }), threads[i].unread > 0,
              let newest = entries[id]?.last(where: { !$0.fromMe })?.serverID else { return }
        threads[i].unread = 0
        // A failure only means that it is marked next time.
        Task { try? await service.markRead(newest, in: id) }
    }

    // MARK: Writing

    /// Tells the other person, now and then, that the user is typing.
    func userTypes(in id: String) {
        guard Date.now.timeIntervalSince(lastTyping) > 3 else { return }
        lastTyping = .now
        connection?.sendTyping(in: id)
    }

    func send(_ text: String, jpeg: Data? = nil, in id: String) {
        let clientID = UUID().uuidString.lowercased()
        let entry = ChatEntry(id: ChatEntry.id(clientID, mine: true), clientID: clientID, serverID: nil, fromMe: true,
                              text: text.trimmingCharacters(in: .whitespacesAndNewlines), isPhoto: jpeg != nil, jpeg: jpeg,
                              liked: false, sentAt: .now, state: .sending)
        entries[id, default: []].append(entry)
        lastTyping = .distantPast
        sendWaiting(in: id)
    }

    func retry(_ entry: ChatEntry, in id: String) {
        update(id) { list in
            if let i = list.firstIndex(where: { $0.id == entry.id }) { list[i].state = .sending }
        }
        sendWaiting(in: id)
    }

    func discard(_ entry: ChatEntry, in id: String) {
        update(id) { $0.removeAll { $0.id == entry.id && $0.serverID == nil } }
    }

    /// Sends one after the other, so they arrive in order.
    private func sendWaiting(in id: String) {
        guard sendingIn.insert(id).inserted else { return }
        let mine = session
        Task {
            while mine == session, let entry = entries[id]?.first(where: { $0.serverID == nil && $0.state == .sending }) {
                do {
                    let sent = try await service.send(entry, in: id, myID: myID)
                    guard mine == session else { return }
                    merge([sent], into: id)
                    noteLast(sent, in: id)
                } catch {
                    guard mine == session else { return }
                    update(id) { list in
                        if let i = list.firstIndex(where: { $0.id == entry.id }) {
                            list[i].state = .failed(offline: error as? APIError == .offline)
                        }
                    }
                    if error as? APIError != .offline { onError(error) }
                }
            }
            if mine == session { sendingIn.remove(id) }
        }
    }

    /// Only for messages from the other person.
    func toggleLike(_ entry: ChatEntry, in id: String) {
        guard !entry.fromMe, let message = entry.serverID else { return }
        let on = !entry.liked
        set(message, liked: on, in: id)
        Task {
            do {
                try await service.like(message, on)
            } catch {
                set(message, liked: !on, in: id)
                onError(error)
            }
        }
    }

    private func set(_ message: String, liked: Bool, in id: String) {
        update(id) { list in
            if let i = list.firstIndex(where: { $0.serverID == message }) { list[i].liked = liked }
        }
    }

    // MARK: Photos

    /// The photo's link expires, so this asks for a new one when needed.
    func photo(_ entry: ChatEntry) async -> UIImage? {
        if let image = photos.object(forKey: entry.id as NSString) { return image }
        var image = entry.jpeg.flatMap(UIImage.init)
        if image == nil, let url = entry.photoURL { image = await Self.download(url) }
        if image == nil, !Task.isCancelled, let id = entry.serverID,
           let url = (try? await service.message(id, myID: myID))?.photoURL { image = await Self.download(url) }
        if let image { photos.setObject(image, forKey: entry.id as NSString) }
        return image
    }

    private static let downloads = URLSession(configuration: .ephemeral) // private: nothing on disk

    private static func download(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await downloads.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return await UIImage(data: data)?.byPreparingForDisplay()
    }
}
