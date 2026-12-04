import SwiftUI

/// Sheets opened from the feed or a creator's profile.
enum FeedSheet: Identifiable {
    case comments(Post), remix(Post), share(Post), match(Creator)

    var id: String {
        switch self {
        case let .comments(p): "comments-\(p.id)"
        case let .remix(p): "remix-\(p.id)"
        case let .share(p): "share-\(p.id)"
        case let .match(c): "match-\(c.handle)"
        }
    }
}

enum HomeRoute: Hashable { case activity }

/// Home tab: Following / For You / Discover, the activity bell, and a
/// creator's profile that slides in from the right.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    @State private var path: [HomeRoute] = []
    @State private var sheet: FeedSheet?
    @State private var profile: Creator?
    /// Negative while the user swipes left towards a profile.
    @State private var reveal: CGFloat = 0
    @State private var revealCreator: Creator?
    @State private var pickerOpen = false

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                let feed = app.feed
                let posts = feed.list(follows: app.follows)
                ZStack(alignment: .top) {
                    if feed.tab == .discover {
                        theme.colors.bg.ignoresSafeArea()
                        DiscoverView(topInset: 60) { post in
                            feed.select(.forYou)
                            feed.go(to: feed.posts.firstIndex(of: post) ?? 0, in: feed.posts)
                        }
                    } else {
                        FeedPager(
                            posts: posts,
                            topInset: geo.safeAreaInsets.top,
                            reveal: $reveal,
                            revealCreator: $revealCreator,
                            pickerOpen: $pickerOpen,
                            onOpenProfile: openProfile,
                            onSheet: { sheet = $0 }
                        )
                        .ignoresSafeArea(edges: .top)

                        LinearGradient(colors: [theme.media.base.opacity(0.55), theme.media.base.opacity(0)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: 120)
                            .ignoresSafeArea(edges: .top)
                            .allowsHitTesting(false)
                    }

                    HomeTopBar(onActivity: openActivity)

                    if let creator = profile ?? revealCreator {
                        ProfileView(subject: .creator(creator), onClose: closeProfile,
                                    onMatch: { sheet = .match($0) })
                            .offset(x: profile != nil ? 0 : geo.size.width + reveal)
                            .transition(.move(edge: .trailing))
                            .overlay(alignment: .leading) {
                                Color.clear
                                    .frame(width: 24)
                                    .contentShape(Rectangle())
                                    .gesture(edgeSwipeBack)
                            }
                            .zIndex(2)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: HomeRoute.self) { _ in ActivityView() }
        }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .themed(themeStore.theme)
                .toastHost()
        }
        .task(id: tickerKey) { await runTicker() }
        .onChange(of: overlayOpen, initial: true) { _, open in app.homeOverlayOpen = open }
        .onAppear(perform: handleDebugJump)
    }

    // MARK: Playback

    private var overlayOpen: Bool { profile != nil || !path.isEmpty }

    private var tickerKey: Bool {
        app.tab == .home && app.feed.tab != .discover && sheet == nil && profile == nil
            && !pickerOpen && path.isEmpty && app.createRequest == nil
    }

    private func runTicker() async {
        guard tickerKey else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { break }
            app.feed.tick(0.1, list: app.feed.list(follows: app.follows))
        }
    }

    // MARK: Navigation

    private func openProfile(_ creator: Creator) {
        app.feed.paused = true
        withAnimation(.smooth(duration: 0.34)) {
            profile = creator
            revealCreator = nil
            reveal = 0
        }
    }

    private func closeProfile() {
        withAnimation(.smooth(duration: 0.34)) { profile = nil }
        app.feed.paused = false
    }

    private func openActivity() {
        app.inbox.activitySeen = true
        path.append(.activity)
    }

    /// Swipe right from the left edge closes a profile, like a back swipe.
    private var edgeSwipeBack: some Gesture {
        DragGesture(minimumDistance: 10)
            .onEnded { value in
                if value.translation.width > 80 { closeProfile() }
            }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: FeedSheet) -> some View {
        switch sheet {
        case let .comments(post): CommentsSheet(post: post)
        case let .remix(post): RemixSheet(post: post) { mode in
                self.sheet = nil
                app.startCreate(mode, source: post)
            }
        case let .share(post): ShareSheet(post: post)
        case let .match(creator): MatchSheet(creator: creator)
        }
    }

    private func handleDebugJump() {
        guard let jump = app.debugJump,
              [.comments, .match, .remix, .share, .profile, .profile2, .activity].contains(jump) else { return }
        app.debugJump = nil
        let first = app.feed.posts.first ?? MockData.posts[0]
        switch jump {
        case .comments: sheet = .comments(first)
        case .match: sheet = .match(first.creator)
        case .remix: sheet = .remix(first)
        case .share: sheet = .share(first)
        case .profile: profile = first.creator
        case .profile2: profile = MockData.ruwan
        case .activity: openActivity()
        default: break
        }
    }
}

/// Bell, feed tabs and search across the top of Home.
private struct HomeTopBar: View {
    let onActivity: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let feed = app.feed
        let onMedia = feed.tab != .discover
        let fg = onMedia ? theme.media.fg : theme.colors.fg
        ZStack {
            HStack(spacing: 22) {
                ForEach(FeedTab.allCases) { tab in
                    let on = feed.tab == tab
                    Button { withAnimation(.easeOut(duration: 0.2)) { feed.select(tab) } } label: {
                        VStack(spacing: 5) {
                            // The bold width is reserved so tabs don't shift on selection.
                            Text(tab.label)
                                .textStyle(theme.type.feedTabSelected)
                                .hidden()
                                .overlay {
                                    Text(tab.label)
                                        .textStyle(on ? theme.type.feedTabSelected : theme.type.feedTab)
                                        .foregroundStyle(on ? fg : (onMedia ? theme.media.fgMuted : theme.colors.mut))
                                        .fixedSize()
                                }
                            Capsule().fill(on ? fg : .clear).frame(width: 22, height: 3)
                        }
                        .padding(.vertical, 6)
                        .shadow(color: onMedia ? .black.opacity(0.35) : .clear, radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }

            HStack {
                Button(action: onActivity) {
                    Image(.notifications)
                        .font(.system(size: 22))
                        .foregroundStyle(fg)
                        .overlay(alignment: .topTrailing) {
                            if app.inbox.newActivityCount > 0 {
                                CountBadge(text: "\(app.inbox.newActivityCount)").offset(x: 9, y: -6)
                            }
                        }
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Activity")

                Spacer()

                if onMedia {
                    Button { withAnimation { feed.select(.discover) } } label: {
                        Image(.search).font(.system(size: 22)).foregroundStyle(fg).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search")
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 44)
        .padding(.top, 4)
        .padding(.bottom, onMedia ? 0 : 10)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .background {
            if !onMedia {
                theme.colors.bg
                    .ignoresSafeArea(edges: .top)
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.colors.bd).frame(height: 1) }
            }
        }
    }
}
