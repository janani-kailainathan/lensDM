import Foundation

// Screens talk to these protocols only. `MockServices` (Core/Mock) backs them
// with the prototype's sample data. Services move to the backend (Core/Network)
// one at a time; `AppConfig.services()` chooses.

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

protocol HoroscopeService {
    /// The reading for a period. `day` is 0 for today, 1 for tomorrow… (Day only).
    func forecast(_ period: ForecastPeriod, day: Int, chart: MyChart) async throws -> Forecast
    /// Days in the next month that are good (or best avoided) for meeting,
    /// visiting family or sending interest.
    func goodDays(from date: Date) async throws -> [GoodDay]
}

protocol AssistantService {
    func reply(to text: String, history: [AssistantMessage]) async throws -> String
}

protocol AccountService {
    /// False for the prototype's sample data.
    var isLive: Bool { get }
    /// What to do when the server ends the session.
    func onSignedOut(_ action: @escaping () -> Void)

    /// Texts a 6-digit sign-in code to a phone number (E.164, e.g. +94771234567).
    func requestCode(phone: String) async throws
    /// Checks the code. True when it matches and the user is signed in.
    func verifyCode(_ code: String, phone: String) async throws -> Bool

    /// Continues the last session, if there is one.
    func restore() async throws -> AccountState
    /// The account as it was when the server last answered. Nil when signed out.
    func lastKnown() -> AccountSnapshot?
    /// Signs in without Apple or Google. Only a `dev` server accepts it.
    func signInForTesting(name: String) async throws -> AccountState
    func signOut() async
    func deleteAccount() async throws

    func currentUser() async throws -> MyProfile
    /// A username nobody has yet, like amaya.lens.
    func freeUsername(_ name: String) async throws -> String
    /// Creates or changes the profile.
    func save(_ profile: MyProfile, dateOfBirth: Date) async throws -> AccountSnapshot
    func save(seeking: PartnerRole) async throws
    func save(_ settings: AccountSettings) async throws
    func save(_ preferences: MatchPreferences) async throws
    /// A web page with everything the server has about the person.
    func exportData() async throws -> Data
    /// These return the new list. The first photo is the main one.
    func addPhoto(_ jpeg: Data) async throws -> [ProfilePhoto]
    func removePhoto(_ id: String) async throws -> [ProfilePhoto]
    func orderPhotos(_ ids: [String]) async throws -> [ProfilePhoto]

    /// Returns the charts, except with sample data.
    func save(_ horoscope: Horoscope) async throws -> SavedHoroscope?

    /// The prototype's ID check.
    func submit(_ verification: Verification) async throws -> Verification.Status
    /// A code to say in the selfie video.
    func verificationCode() async throws -> String
    func submit(_ id: IDSubmission) async throws -> Verification
    func verification() async throws -> Verification
}

extension AccountService { // for the sample data, which never asks
    func lastKnown() -> AccountSnapshot? { nil }
    func verificationCode() async throws -> String { "0000" }
    func submit(_ id: IDSubmission) async throws -> Verification { Verification() }
    func verification() async throws -> Verification { Verification() }
}

/// The set of services the app runs on.
struct AppServices {
    var feed: any FeedService
    var match: any MatchService
    var inbox: any InboxService
    var assistant: any AssistantService
    var account: any AccountService
    var horoscope: any HoroscopeService
    /// Real posts and people. Nil with sample data.
    var social: LiveSocialService?
    /// Real conversations. Nil with sample data.
    var chat: LiveChatService?
    /// The free month and payments. Nil with sample data.
    var plan: LivePlanService?
    /// Nil with sample data.
    var notifier: Notifier?

    static let mock = AppServices(
        feed: MockFeedService(),
        match: MockMatchService(),
        inbox: MockInboxService(),
        assistant: MockAssistantService(),
        account: MockAccountService(),
        horoscope: MockHoroscopeService()
    )
}
