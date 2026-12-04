import SwiftUI

/// The signed-in app: the current tab above the tab bar. The camera opens
/// full screen over everything.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        VStack(spacing: 0) {
            Group {
                switch app.tab {
                case .home, .create: HomeView()
                case .ask: AssistantView()
                case .inbox: InboxView()
                case .me: MeView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !app.tabBarHidden { TabBar() }
        }
        .background(theme.colors.bg.ignoresSafeArea())
        .fullScreenCover(item: $app.createRequest) { request in
            CreateView(request: request)
                .themed(themeStore.theme)
                .toastHost()
        }
    }
}

struct TabBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private struct Item {
        let tab: AppTab
        let icon: Icon
        let selectedIcon: Icon
        let label: String
    }

    private let items: [Item] = [
        Item(tab: .home, icon: .home, selectedIcon: .homeFill, label: "Home"),
        Item(tab: .ask, icon: .sparkles, selectedIcon: .sparkles, label: "Ask"),
        Item(tab: .create, icon: .add, selectedIcon: .add, label: "Create"),
        Item(tab: .inbox, icon: .forum, selectedIcon: .forumFill, label: "Inbox"),
        Item(tab: .me, icon: .person, selectedIcon: .personFill, label: "Me"),
    ]

    var body: some View {
        let c = theme.colors
        HStack(spacing: 0) {
            ForEach(items, id: \.tab) { item in
                let selected = app.tab == item.tab
                Button { app.select(item.tab) } label: {
                    if item.tab == .create {
                        Image(.add)
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(c.pfg)
                            .frame(width: 50, height: 34)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(c.pri))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 3) {
                            Image(selected ? item.selectedIcon : item.icon)
                                .font(.system(size: 22))
                                .frame(height: 28)
                                .overlay(alignment: .topTrailing) {
                                    if item.tab == .inbox, app.inbox.badgeCount > 0 {
                                        CountBadge(text: "\(app.inbox.badgeCount)")
                                            .offset(x: 12, y: -3)
                                    }
                                }
                            Text(item.label).textStyle(theme.type.caption)
                        }
                        .foregroundStyle(selected ? c.fg : c.mut)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.tab == .inbox && app.inbox.badgeCount > 0
                    ? "\(item.label), \(app.inbox.badgeCount) new" : item.label)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .frame(height: theme.metrics.tabBar)
        // Like iOS's own tab bar: labels stay compact at large text sizes.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .background(c.card.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(c.bd).frame(height: 1) }
    }
}
