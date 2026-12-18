import SwiftUI

/// The signed-in app: a native tab bar (Liquid Glass on iOS 26) with Home,
/// Inbox, LDM, Horoscope and Me, icons only. LDM is not a screen of its own:
/// its tab opens the assistant card over whatever is showing. The camera
/// opens full screen over everything.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let _ = Self.badgesStyled
        TabView(selection: tabSelection) {
            // Icons only, as in the design; the names stay for VoiceOver.
            Tab(value: AppTab.home) {
                HomeView().tabBarHiddenWhen(app.tabBarHidden).assistantOverlay()
            } label: { tabLabel("Home", .home, .home) }
            Tab(value: AppTab.inbox) {
                InboxView().tabBarHiddenWhen(app.tabBarHidden).assistantOverlay()
            } label: { tabLabel("Inbox", .forum, .inbox) }
            // A dot, not a count, when something is new.
            .badge(app.inbox.badgeCount > 0 ? Text(verbatim: " ") : nil)
            Tab(value: AppTab.ask) {
                // Never shown: selecting LDM opens the assistant instead.
                Color.clear
            } label: { tabLabel("LDM", .sparkles, .ask) }
            Tab(value: AppTab.horoscope) {
                HoroscopeTabView().tabBarHiddenWhen(app.tabBarHidden).assistantOverlay()
            } label: { tabLabel("Horoscope", .nightsStay, .horoscope) }
            Tab(value: AppTab.me) {
                MeView().tabBarHiddenWhen(app.tabBarHidden).assistantOverlay()
            } label: { tabLabel("Me", .person, .me) }
        }
        .tint(app.mediaOnScreen ? theme.media.fg : theme.colors.pri)
        .background(theme.colors.bg.ignoresSafeArea())
        .fullScreenCover(item: $app.createRequest) { request in
            CreateView(request: request)
                .themed(themeStore.theme)
                .toastHost()
        }
    }

    /// The Inbox dot in the brand colour rather than the system red, which
    /// the palette keeps for errors.
    private static let badgesStyled: Void = styleBadges()

    static func styleBadges() {
        let set = PaletteSet.current
        let brand = UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? set.dark.pri : set.light.pri)
        }
        let appearance = UITabBarAppearance()
        appearance.configureWithDefaultBackground()
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance,
                       appearance.compactInlineLayoutAppearance] {
            layout.normal.badgeBackgroundColor = brand
            layout.selected.badgeBackgroundColor = brand
        }
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    /// Outline icons, filled when selected, as in the design. LDM turns
    /// blue while its card is open.
    private func tabLabel(_ title: String, _ icon: Icon, _ tab: AppTab) -> some View {
        Label { Text(title) } icon: {
            if tab == .ask && app.assistantOpen,
               let blue = UIImage(systemName: icon.rawValue)?
                .withTintColor(UIColor(theme.colors.pri), renderingMode: .alwaysOriginal) {
                Image(uiImage: blue)
            } else {
                Image(icon).environment(\.symbolVariants, app.tab == tab ? .fill : .none)
            }
        }
        .labelStyle(.iconOnly)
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
