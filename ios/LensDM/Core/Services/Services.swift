import Foundation

// Screens talk to these protocols only. `MockServices` (Core/Mock) backs them
// with the prototype's sample data; a backend-backed set (Core/Network) will
// replace it without any screen changing. Choose the set in `AppServices`.

protocol FeedService {
    func posts() async throws -> [Post]
    func comments(for post: Post) async throws -> [Comment]
    func trendingSounds() async throws -> [(sound: Sound, uses: String)]
    func sounds() async throws -> [Sound]
    func trendingTags() async throws -> [String]
}

protocol MatchService {
    /// Public facts about someone (age, city, job, community, chart).
    func facts(for handle: String) async throws -> MatchFacts?
    /// Compatibility between the current user and `handle`, or nil if either
    /// side has no chart.
    func report(for handle: String, myChart: MyChart) async throws -> MatchReport?
    /// The current user's chart, computed from their birth details.
    func chart(for horoscope: Horoscope) async throws -> MyChart
}

protocol InboxService {
    func activity() async throws -> [ActivityItem]
    func conversations() async throws -> [Conversation]
    /// Sends a message. The mock answers with a canned reply.
    func send(_ text: String, in conversation: Conversation) async throws -> ChatMessage?
    /// Interests received and sent.
    func interests() async throws -> [Interest]
    func sendInterest(to creator: Creator, note: String) async throws -> Interest
    func withdraw(_ interest: Interest) async throws
    /// Accept or decline a received interest.
    func respond(to interest: Interest, accept: Bool) async throws -> Interest
}

protocol AssistantService {
    func reply(to text: String, history: [AssistantMessage]) async throws -> String
}

protocol AccountService {
    func currentUser() async throws -> MyProfile
    func save(_ profile: MyProfile) async throws
    func save(_ horoscope: Horoscope) async throws
    func submit(_ verification: Verification) async throws -> Verification.Status
}

/// The set of services the app runs on.
struct AppServices {
    var feed: any FeedService
    var match: any MatchService
    var inbox: any InboxService
    var assistant: any AssistantService
    var account: any AccountService

    static let mock = AppServices(
        feed: MockFeedService(),
        match: MockMatchService(),
        inbox: MockInboxService(),
        assistant: MockAssistantService(),
        account: MockAccountService()
    )
}
