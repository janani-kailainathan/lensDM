import SwiftUI

/// The signed-in app: a stock iOS tab bar (Liquid Glass) with Home, Inbox,
/// Horoscope and Me together, and LDM apart on the right (the system's
/// place for a search-role tab). The camera opens full screen over
/// everything.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var scenePhase

    /// The number on the app's icon. Nil until it is known.
    private var unread: Int? {
        guard let chat = app.chat, !chat.isLoading, !app.inbox.isLoading else { return nil }
        return app.inbox.badgeCount + chat.unreadThreads
    }

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab("Home", systemImage: Icon.home.rawValue, value: AppTab.home) {
                HomeView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("Inbox", systemImage: Icon.forum.rawValue, value: AppTab.inbox) {
                Group { if app.isLive { RequestsView() } else { InboxView() } }.tabBarHiddenWhen(app.tabBarHidden)
            }
            .badge(app.inbox.badgeCount + (app.chat?.unreadThreads ?? 0))
            Tab("Horoscope", systemImage: Icon.nightsStay.rawValue, value: AppTab.horoscope) {
                HoroscopeTabView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("Me", systemImage: Icon.person.rawValue, value: AppTab.me) {
                MeView().tabBarHiddenWhen(app.tabBarHidden)
            }
            if !app.isLive { // after launch, with the AI plan
                Tab("LDM", systemImage: Icon.sparkles.rawValue, value: AppTab.ask, role: .search) {
                    AssistantView()
                }
            }
        }
        .tint(app.mediaOnScreen ? theme.media.fg : theme.colors.pri)
        .background(theme.colors.bg.ignoresSafeArea())
        // Connected while the app is open; loads everything on each connect.
        .task(id: scenePhase == .background) {
            if scenePhase != .background, let id = app.me.id { await app.chat?.run(myID: id) }
        }
        .task(id: app.me.id) { if app.isLive, let id = app.me.id { app.drafts.open(id) } }
        .task {
            guard app.isLive, LiveIDCheck.reopens else { return }
            LiveIDCheck.reopens = false
            app.openMyProfile(tab: "verify")
        }
        // Also one that was opened before signing in.
        .task(id: app.link) { await app.openLink() }
        .onChange(of: unread, initial: true) { _, count in
            // Not before everything is loaded, or the number would blink.
            if app.isLive, let count { app.notifier?.setBadge(count) }
        }
        .alert("Get verified first", isPresented: $app.asksToVerify) {
            Button("Not now", role: .cancel) {}
            Button("Get verified") { app.openMyProfile(tab: "verify") }
        } message: {
            Text("Only people whose ID we've checked can send or accept interests.")
        }
        .alert(app.plan?.info?.grace == true ? "Payment failed" : "Your free month is nearly over", isPresented: $app.remindsOfPlan) {
            Button("Later", role: .cancel) {}
            Button("See the plan") { app.showsPlan = true }
        } message: {
            Text(app.plan?.info?.detail ?? "")
        }
        .sheet(isPresented: $app.showsPlan) {
            PlanView(required: false).sheetThemed(theme).toastHost()
        }
        .fullScreenCover(item: $app.createRequest) { request in
            Group {
                if app.isLive { NewPhotoPostView(draft: request.draft) } else { CreateView(request: request) }
            }
                .themed(themeStore.theme)
                .toastHost()
        }
    }
}

private extension View {
    func tabBarHiddenWhen(_ hidden: Bool) -> some View {
        toolbarVisibility(hidden ? .hidden : .visible, for: .tabBar)
    }
}
