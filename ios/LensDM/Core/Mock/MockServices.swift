import Foundation

// In-memory services backed by MockData. Delays imitate the network so the
// loading and typing states can be seen.

struct MockFeedService: FeedService {
    func posts() async throws -> [Post] {
        try await Task.sleep(for: .milliseconds(600))
        return MockData.posts
    }

    func comments(for post: Post) async throws -> [Comment] {
        try await Task.sleep(for: .milliseconds(400))
        var list: [Comment] = []
        if let top = MockData.topComments[post.id] {
            list.append(Comment(id: post.id + "t", author: top.name, text: top.text, time: "1h", likes: post.likeCount / 40))
        }
        list += MockData.commonComments.enumerated().map { i, c in
            Comment(id: "\(post.id)c\(i)", author: c.name, text: c.text, time: c.time, likes: c.likes)
        }
        return list
    }

    func trendingSounds() async throws -> [(sound: Sound, uses: String)] {
        [(MockData.sounds[0], "18.2K videos"), (MockData.sounds[1], "41K videos")]
    }

    func sounds() async throws -> [Sound] { MockData.sounds }

    func trendingTags() async throws -> [String] { MockData.tags }
}

struct MockMatchService: MatchService {
    func facts(for handle: String) async throws -> MatchFacts? { MockData.facts[handle]?.facts }

    func report(for handle: String, myChart: MyChart) async throws -> MatchReport? {
        guard let entry = MockData.facts[handle] else { return nil }
        let facts = entry.facts
        let points = entry.porondam
        // Prototype scoring: 70% porondam, 30% numerology. The real score
        // will come from the backend's matching engines.
        let numScore = [8, 7, 9, 6, 7, 5, 8, 6, 7][abs(Numerology.single(myChart.lifePath) - facts.lifePath)]
        let porondamTotal = points.reduce(0, +)
        let percent = Int((Double(porondamTotal) / 20 * 70 + Double(numScore) / 10 * 30).rounded())
        let mine = myChart.lifePath, theirs = facts.lifePath
        let ending = mine == theirs
            ? "share the same outlook, so everyday decisions tend to come easily."
            : numScore >= 8 ? "tend to balance each other well: one brings what the other is missing."
            : numScore >= 6 ? "share enough common ground, with room to learn from each other."
            : "see the world differently. It can work well with patience on both sides."
        let text = "A \(Numerology.trait(mine).lowercased()) (\(mine)) and a \(Numerology.trait(theirs).lowercased()) (\(theirs)) " + ending

        return MatchReport(
            facts: facts,
            percent: percent,
            porondam: zip(MockData.porondamFactors, points).map { ($0, $1) },
            porutham: zip(MockData.poruthamFactors, points).map { ($0, $1 > 0) },
            myLifePath: mine,
            theirLifePath: theirs,
            numerologyScore: numScore,
            numerologyText: text,
            rajjuFails: points[8] == 0
        )
    }

    func chart(for horoscope: Horoscope) async throws -> MyChart {
        var chart = MockData.myChart
        let lifePath = Numerology.lifePath(horoscope.dateOfBirth)
        chart.lifePath = lifePath
        chart.numerology = NumerologyChart(lifePath: lifePath,
                                           destiny: Numerology.destiny(horoscope.nameAtBirth),
                                           soulUrge: Numerology.soulUrge(horoscope.nameAtBirth))
        return chart
    }
}

struct MockInboxService: InboxService {
    func activity() async throws -> [ActivityItem] {
        try await Task.sleep(for: .milliseconds(500))
        return MockData.activity
    }

    func conversations() async throws -> [Conversation] {
        try await Task.sleep(for: .milliseconds(500))
        return MockData.conversations
    }

    func interests() async throws -> [Interest] { MockData.sampleInterests }

    func sendInterest(to creator: Creator, note: String) async throws -> Interest {
        Interest(id: UUID().uuidString, person: creator, direction: .sent, status: .pending, note: note, time: "now")
    }

    func withdraw(_ interest: Interest) async throws {}

    func respond(to interest: Interest, accept: Bool) async throws -> Interest {
        var updated = interest
        updated.status = accept ? .accepted : .declined
        return updated
    }

    func send(_ text: String, in conversation: Conversation) async throws -> ChatMessage? {
        try await Task.sleep(for: .seconds(1.6))
        guard var reply = MockData.cannedReplies[conversation.id] else { return nil }
        reply = ChatMessage(id: UUID().uuidString, fromMe: false, sender: reply.sender, text: reply.text,
                            time: Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
        return reply
    }
}

struct MockAssistantService: AssistantService {
    func reply(to text: String, history: [AssistantMessage]) async throws -> String {
        try await Task.sleep(for: .seconds(1.5))
        let answered = history.filter { !$0.mine }.count
        return MockData.assistantReplies[answered % MockData.assistantReplies.count]
    }
}

struct MockAccountService: AccountService {
    var isLive: Bool { false }
    func onSignedOut(_ action: @escaping () -> Void) {}
    func restore() async throws -> AccountState { .signedOut }
    func signInForTesting(name: String) async throws -> AccountState { .needsProfile }
    func signOut() async {}
    func deleteAccount() async throws {}
    func requestCode(phone: String) async throws {}
    /// Any six digits sign in.
    func verifyCode(_ code: String, phone: String) async throws -> Bool { code.count == 6 }
    func currentUser() async throws -> MyProfile { MockData.me }
    func freeUsername(_ name: String) async throws -> String { name + ".lens" }
    func save(_ profile: MyProfile, dateOfBirth: Date) async throws -> AccountSnapshot {
        AccountSnapshot(profile: profile, dateOfBirth: dateOfBirth, verified: false, posts: 0,
                        settings: AccountSettings(language: .english, visibility: .everyone, paused: false,
                                                  notifyInterests: true, notifyMessages: true), logins: [])
    }
    func save(seeking: PartnerRole) async throws {}
    func save(_ settings: AccountSettings) async throws {}
    func save(_ preferences: MatchPreferences) async throws {}
    func exportData() async throws -> Data { Data() }
    func addPhoto(_ jpeg: Data) async throws -> [ProfilePhoto] { [] }
    func removePhoto(_ id: String) async throws -> [ProfilePhoto] { [] }
    func orderPhotos(_ ids: [String]) async throws -> [ProfilePhoto] { [] }
    func save(_ horoscope: Horoscope) async throws -> SavedHoroscope? { nil }
    func submit(_ verification: Verification) async throws -> Verification.Status { .pending }
}
