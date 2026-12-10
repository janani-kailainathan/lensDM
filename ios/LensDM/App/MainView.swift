import SwiftUI

/// The signed-in app: a native tab bar (Liquid Glass on iOS 26) with Home,
/// Inbox, LDM, Horoscope and Me. LDM is not a screen of its own: its tab
/// opens the assistant as a sheet over whatever is showing. The camera opens
/// full screen over everything.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: Icon.home.rawValue, value: AppTab.home) {
                HomeView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("Inbox", systemImage: Icon.forum.rawValue, value: AppTab.inbox) {
                InboxView().tabBarHiddenWhen(app.tabBarHidden)
            }
            .badge(app.inbox.badgeCount)
            Tab("LDM", systemImage: Icon.sparkles.rawValue, value: AppTab.ask) {
                // Never shown: selecting LDM opens the assistant sheet instead.
                Color.clear
            }
            Tab("Horoscope", systemImage: Icon.moonStars.rawValue, value: AppTab.horoscope) {
                HoroscopeTabView().tabBarHiddenWhen(app.tabBarHidden)
            }
            Tab("Me", systemImage: Icon.person.rawValue, value: AppTab.me) {
                MeView().tabBarHiddenWhen(app.tabBarHidden)
            }
        }
        .tint(app.mediaOnScreen ? theme.media.fg : theme.colors.pri)
        .background(theme.colors.bg.ignoresSafeArea())
        .sheet(isPresented: $app.assistantOpen) {
            AssistantView()
                .themed(themeStore.theme)
                .toastHost()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .fullScreenCover(item: $app.createRequest) { request in
            CreateView(request: request)
                .themed(themeStore.theme)
                .toastHost()
        }
    }

    /// Tab selection that turns the LDM tab into a toggle for the assistant.
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { app.tab },
            set: { app.select($0) }
        )
    }
}

private extension View {
    func tabBarHiddenWhen(_ hidden: Bool) -> some View {
        toolbarVisibility(hidden ? .hidden : .visible, for: .tabBar)
    }
}
