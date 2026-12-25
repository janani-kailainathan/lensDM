import SwiftUI

/// The signed-in app: a stock iOS tab bar (Liquid Glass) with Home, Inbox,
/// Horoscope and Me together, and LDM apart on the right (the system's
/// place for a search-role tab). The camera opens full screen over
/// everything.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab("Home", systemImage: Icon.home.rawValue, value: AppTab.home) {
                HomeView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("Inbox", systemImage: Icon.forum.rawValue, value: AppTab.inbox) {
                InboxView().tabBarHiddenWhen(app.tabBarHidden)
            }
            .badge(app.inbox.badgeCount)
            Tab("Horoscope", systemImage: Icon.nightsStay.rawValue, value: AppTab.horoscope) {
                HoroscopeTabView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("Me", systemImage: Icon.person.rawValue, value: AppTab.me) {
                MeView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("LDM", systemImage: Icon.sparkles.rawValue, value: AppTab.ask, role: .search) {
                AssistantView()
            }
        }
        .tint(app.mediaOnScreen ? theme.media.fg : theme.colors.pri)
        .background(theme.colors.bg.ignoresSafeArea())
        .fullScreenCover(item: $app.createRequest) { request in
            Group {
                if app.isLive { NewPhotoPostView() } else { CreateView(request: request) }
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
