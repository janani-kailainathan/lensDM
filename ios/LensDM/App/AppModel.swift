import SwiftUI
import Observation

enum AppTab: Hashable {
    /// `ask` is the LDM tab, on its own at the right of the tab bar.
    case home, inbox, ask, horoscope, me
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
    var draft: PostDraft?
}

/// App-wide state shared by every screen. Feature state that outlives a
/// screen (feed position, chats, assistant) lives in the models it owns.
@Observable
final class AppModel {
    enum Phase: Equatable {
        /// Asking the server who is signed in.
        case loading
        /// That failed; the text says why.
        case problem(String)
        case onboarding, app
        /// The free month or plan has ended.
        case plan
    }

    let services: AppServices
    let feed: FeedModel
    let inbox: InboxModel
    /// Nil with sample data.
    let chat: ChatModel?
    /// Nil with sample data.
    let plan: PlanModel?
    var showsPlan = false
    /// The free month is nearly over, or a payment failed.
    var remindsOfPlan = false
    let assistant: AssistantModel
    let blindDate = BlindDateModel()

    var phase: Phase
    var onboardingStep = 0
    /// Phone sign-up over the welcome screen (number, then code).
    var signUpStage: SignUpStage?
    var tab: AppTab = .home
    var createRequest: CreateRequest?

    /// The account as the server last had it. Nil with sample data.
    var saved: AccountSnapshot? { didSet { savedChanges += 1 } }
    @ObservationIgnored var savedChanges = 0
    /// The app was opened without the server, from what this phone remembers.
    @ObservationIgnored var isFromCopy = false
    @ObservationIgnored var isCatchingUp = false
    var me: MyProfile = MockData.me
    var horoscope: Horoscope = MockData.horoscope
    var myChart: MyChart = MockData.myChart
    var verification = Verification()
    var prefs = SettingsPrefs()
    var matchPreferences = MatchPreferences()
    @ObservationIgnored var savingPreferences: Task<Void, Never>?
    /// The account's language once signed in, and the phone's before.
    var language: AppLanguage {
        get { Language.current }
        set {
            Language.choose(newValue)
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.languageKey)
        }
    }
    static let languageKey = "accountLanguage"
    var interests: Set<String> = ["Cooking", "Music"]
    var follows: Set<String> = []
    /// Handles of people whose posts the user doesn't want, as far as the app met them.
    var muted: Set<String> = []
    var myPostCount = 2
    var lastPostIsNew = false

    /// Profiles whose dark cover is under the status bar right now.
    private var coversUnderStatusBar: Set<UUID> = []
    /// True while a profile's dark cover sits under the status bar.
    var coverUnderStatusBar: Bool { !coversUnderStatusBar.isEmpty }

    func setCover(_ id: UUID, underStatusBar: Bool) {
        if underStatusBar { coversUnderStatusBar.insert(id) } else { coversUnderStatusBar.remove(id) }
    }
    /// Screens on show that hide the tab bar (see `hidesTabBar()`).
    private var tabBarHiders: Set<UUID> = []
    /// True while a page that hides the tab bar is on screen.
    var tabBarHidden: Bool { !tabBarHiders.isEmpty }

    func setTabBarHidden(_ id: UUID, _ hidden: Bool) {
        if hidden { tabBarHiders.insert(id) } else { tabBarHiders.remove(id) }
    }
    /// True while Activity or a creator's profile covers the home feed.
    var homeOverlayOpen = false
    /// Screen to open on launch (debug builds, see DebugJump).
    var debugJump: DebugJump?

    /// True when dark media (feed, blind date or camera) fills the screen.
    var mediaOnScreen: Bool {
        if createRequest != nil { return true }
        return phase == .app && tab == .home && !homeOverlayOpen
    }

    /// Whether a new person chose Bride or Groom. Nothing is chosen for them,
    /// since it can't change after the ID check.
    var choseGender = false
    /// Someone who isn't verified tried something only verified people can.
    var asksToVerify = false

    private(set) var toast: String?
    private var toastTask: Task<Void, Never>?

    init(services: AppServices = .mock, startInApp: Bool = false) {
        self.services = services
        feed = FeedModel(services: services)
        inbox = InboxModel(services: services)
        chat = services.chat.map(ChatModel.init)
        plan = services.plan.map(PlanModel.init)
        assistant = AssistantModel(services: services)
        phase = startInApp ? .app : .onboarding
        if services.account.isLive {
            phase = .loading
            me = .blank
            notifier?.onTap = { [weak self] in
                self?.tapped = $0
                self?.openTapped()
            }
            notifier?.shows = { [weak self] in self?.shows($0) ?? false }
            services.plan?.onPlanRequired { [weak self] in self?.planEnded() }
            chat?.onError = { [weak self] in self?.showError($0) }
            chat?.onRequestsChanged = { [weak self] in await self?.refreshRequests() }
            chat?.onConnected = { [weak self] in await self?.connected() }
            feed.onError = { [weak self] in self?.showError($0) }
            feed.onFollowed = { [weak self] in self?.follows.formUnion($0) }
        }
    }

    func load() async {
        if !isLive, let user = try? await services.account.currentUser() { me = user }
        await refreshChart()
        await inbox.load()
    }

    /// Recomputes the user's chart and every match score after the birth
    /// details change.
    func refreshChart() async {
        if !isLive, let chart = try? await services.match.chart(for: horoscope) { myChart = chart }
        await feed.load(myChart: myChart, seeking: me.seeking)
        await feed.score(again: true)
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
        if creator.profileID != nil { return setFollowing(creator, !isFollowing(creator)) }
        if follows.remove(creator.handle) == nil {
            follows.insert(creator.handle)
            showToast("Following @\(creator.handle)")
        }
    }

    func hasSentInterest(_ creator: Creator) -> Bool { inbox.sentInterest(to: creator) != nil }

    /// Whether someone fits the user's preference, so gets a match chip,
    /// a score and the Send interest button.
    func fitsPreference(_ creator: Creator) -> Bool { creator.role == me.seeking }

    /// Only the systems the user picked, in the app's order.
    func chosen(_ all: Compatibility) -> Compatibility {
        Compatibility(results: chosenSystems.compactMap { system in all.results.first { $0.system == system } })
    }

    /// How well the author of a real post fits. Nil if they can't be compared.
    func fit(with creator: Creator) -> Compatibility? {
        guard let all = creator.profileID.flatMap({ feed.fits[$0] }) else { return nil }
        let shown = chosen(all)
        return shown.main == nil ? nil : shown
    }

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

    /// Where things stand with someone, for the interest button on the
    /// compatibility sheet and profiles.
    enum InterestState { case none, sent, received, accepted }

    func interestState(with creator: Creator) -> InterestState {
        if inbox.match(with: creator) != nil { return .accepted }
        guard let interest = inbox.interest(with: creator) else { return .none }
        switch (interest.status, interest.direction) {
        case (.accepted, _): return .accepted
        case (.pending, .received): return .received
        case (.pending, .sent): return .sent
        case (.declined, _): return .none
        }
    }

    /// The interest button: send, accept, or message once both said yes.
    func interestAction(_ creator: Creator) {
        switch interestState(with: creator) {
        case .none: toggleInterest(creator)
        case .sent: showToast("Waiting for \(creator.firstName) to reply")
        case .received:
            guard let interest = inbox.interest(with: creator) else { return }
            Task { if await accept(interest) != nil { openChat(with: creator) } }
        case .accepted: openChat(with: creator)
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

    /// The sound of the post on screen.
    let sound = SoundPlayer()

    /// A shared link to open, and then what Home should show for it.
    var link: SharedLink?
    var linked: HomeRoute?

    /// Posts kept on this phone for later.
    let drafts = DraftStore()

    /// How often someone was blocked or muted, for lists that must load again.
    var blocks = 0

    /// The Horoscope tab should show My chart next.
    var showsMyChart = false

    func openMyChart() {
        showsMyChart = true
        tab = .horoscope
    }

    /// A chat to open when the Inbox tab next appears.
    var pendingChat: String?
    /// The Inbox should show its first page.
    var showsInboxTop = false

    // MARK: Notifications

    var notifier: Notifier? { services.notifier }
    /// A notification that was tapped, until the app is ready to open it.
    @ObservationIgnored private var tapped: PushInfo?

    /// Opens what the tapped notification is about.
    func openTapped() {
        guard phase == .app, let info = tapped else { return }
        tapped = nil
        showsPlan = false
        if let id = info.conversationID { pendingChat = id } else { showsInboxTop = true }
        tab = .inbox
    }

    /// While the app is open, only what isn't on the screen anyway.
    private func shows(_ info: PushInfo) -> Bool {
        guard phase == .app else { return false }
        return switch info.kind {
        case .message: !(info.conversationID.map { chat?.isOnScreen($0) ?? false } ?? false)
        case .interest: true
        case .match: false // the app says it itself, see refreshRequests
        }
    }

    /// Switches to Inbox and opens the chat with someone (once an interest
    /// is accepted).
    func openChat(with creator: Creator) {
        if isLive {
            guard let match = inbox.match(with: creator) else { return }
            pendingChat = match.conversationID
            return tab = .inbox
        }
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
        self.tab = tab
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
        guard !isLive else { return showToast(tr("Welcome, \(me.firstName)")) }
        let names = chosenSystems.map(\.name)
        showToast("Matches show \(names.formatted(.list(type: .and)))")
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
