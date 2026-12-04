import SwiftUI
import Observation

enum AppTab: Hashable {
    case home, ask, create, inbox, me
}

enum CreateMode: String, Identifiable {
    case normal, duet, stitch, green
    var id: String { rawValue }
}

/// A request to open the camera, from the + tab or a Remix option.
struct CreateRequest: Identifiable {
    let id = UUID()
    var mode: CreateMode
    var source: Post?
}

/// App-wide state shared by every screen. Feature state that outlives a
/// screen (feed position, chats, assistant) lives in the models it owns.
@Observable
final class AppModel {
    enum Phase { case onboarding, app }

    let services: AppServices
    let feed: FeedModel
    let inbox: InboxModel
    let assistant: AssistantModel

    var phase: Phase
    var onboardingStep = 0
    var tab: AppTab = .home
    var createRequest: CreateRequest?

    var me: MyProfile = MockData.me
    var horoscope: Horoscope = MockData.horoscope
    var myChart: MyChart = MockData.myChart
    var verification = Verification()
    var language: AppLanguage = .english
    var interests: Set<String> = ["Cooking", "Music"]
    var follows: Set<String> = []
    var myPostCount = 2
    var lastPostIsNew = false

    /// Profiles whose dark cover is under the status bar right now.
    private var coversUnderStatusBar: Set<UUID> = []
    /// True while a profile's dark cover sits under the status bar.
    var coverUnderStatusBar: Bool { !coversUnderStatusBar.isEmpty }

    func setCover(_ id: UUID, underStatusBar: Bool) {
        if underStatusBar { coversUnderStatusBar.insert(id) } else { coversUnderStatusBar.remove(id) }
    }
    /// Hides the tab bar while a full-screen chat is open.
    var tabBarHidden = false
    /// True while Activity or a creator's profile covers the home feed.
    var homeOverlayOpen = false
    /// Screen to open on launch (debug builds, see DebugJump).
    var debugJump: DebugJump?

    /// True when dark media (feed or camera) fills the screen.
    var mediaOnScreen: Bool {
        if createRequest != nil { return true }
        return phase == .app && tab == .home && feed.tab != .discover && !homeOverlayOpen
    }

    private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    init(services: AppServices = .mock, startInApp: Bool = false) {
        self.services = services
        feed = FeedModel(services: services)
        inbox = InboxModel(services: services)
        assistant = AssistantModel(services: services)
        phase = startInApp ? .app : .onboarding
    }

    func load() async {
        if let user = try? await services.account.currentUser() { me = user }
        await refreshChart()
        await inbox.load()
    }

    /// Recomputes the user's chart and every match score after the birth
    /// details change.
    func refreshChart() async {
        if let chart = try? await services.match.chart(for: horoscope) { myChart = chart }
        await feed.load(myChart: myChart, seeking: me.seeking)
    }

    // MARK: Toast

    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { toast = message }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { toast = nil }
        }
    }

    // MARK: Social

    func isFollowing(_ creator: Creator) -> Bool { follows.contains(creator.handle) }

    func toggleFollow(_ creator: Creator) {
        if follows.remove(creator.handle) == nil {
            follows.insert(creator.handle)
            showToast("Following @\(creator.handle)")
        }
    }

    func hasSentInterest(_ creator: Creator) -> Bool { inbox.sentInterest(to: creator) != nil }

    /// Whether someone fits the user's preference, so gets a match chip,
    /// a score and the Send interest button.
    func fitsPreference(_ creator: Creator) -> Bool { creator.role == me.seeking }

    /// Sends an interest, or withdraws one still waiting for an answer.
    func toggleInterest(_ creator: Creator) {
        Task {
            if hasSentInterest(creator) {
                await inbox.withdraw(from: creator)
            } else {
                let report = feed.report(for: creator)
                let note = report.map { "\($0.porondamTotal)/20 porondam" } ?? ""
                await inbox.send(to: creator, note: note)
                Haptics.success()
                showToast("Interest sent to \(creator.firstName)")
            }
        }
    }

    /// Accepts a received interest: celebrates, and opens the chat.
    func accept(_ interest: Interest) async -> String? {
        let chat = await inbox.respond(to: interest, accept: true)
        Haptics.success()
        withAnimation(.spring(duration: 0.4)) { celebration = Celebration(name: interest.person.firstName) }
        return chat
    }

    /// A Me tab section to open next (e.g. "details" from an empty state).
    var pendingMeTab: String?

    func openMyProfile(tab: String) {
        pendingMeTab = tab
        self.tab = .me
    }

    /// A chat to open when the Inbox tab next appears.
    var pendingChat: String?

    /// Switches to Inbox and opens the chat with someone (once an interest
    /// is accepted).
    func openChat(with creator: Creator) {
        pendingChat = inbox.openChat(with: creator)
        tab = .inbox
    }

    // MARK: Celebration

    struct Celebration: Identifiable, Equatable {
        let id = UUID()
        let name: String
    }

    /// "You and Nethmi can now chat", shown briefly after accepting.
    var celebration: Celebration?

    // MARK: Navigation

    func select(_ tab: AppTab) {
        if tab == .create {
            startCreate(.normal, source: nil)
        } else {
            self.tab = tab
        }
    }

    func startCreate(_ mode: CreateMode, source: Post?) {
        createRequest = CreateRequest(mode: mode, source: source)
    }

    func didPost() {
        myPostCount += 1
        lastPostIsNew = true
        createRequest = nil
        tab = .me
        showToast("Posted. It is on your profile now.")
    }

    // MARK: Onboarding

    func finishOnboarding() {
        withAnimation(.easeInOut(duration: 0.3)) {
            phase = .app
            tab = .home
        }
        let order = switch horoscope.style {
        case .porondam: "porondam"
        case .porutham: "porutham"
        case .both: "porondam and porutham"
        }
        showToast("Matches are sorted by \(order)")
    }

    func skipOnboarding() {
        withAnimation(.easeInOut(duration: 0.3)) {
            phase = .app
            tab = .home
        }
    }

    func submitVerification() async {
        guard verification.isReady else { return }
        if let status = try? await services.account.submit(verification) {
            verification.status = status
        }
        showToast("ID submitted. Review takes up to 24 hours.")
    }
}
