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

enum HomeRoute: Hashable { case discover, people(Creator, PeopleListView.Kind) }

/// Home tab: Blind date / For You over full-screen media, search (Discover)
/// on the left, + (Create) on the right, and a creator's profile that slides
/// in from the right.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    @State private var path: [HomeRoute] = []
    @State private var sheet: FeedSheet?
    /// The comments panel (not a system sheet: the design's is edge to edge).
    @State private var commentsPost: Post?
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
                    if feed.tab == .blindDate {
                        BlindDateView()
                    } else {
                        FeedPager(
                            posts: posts,
                            topInset: geo.safeAreaInsets.top,
                            bottomInset: geo.safeAreaInsets.bottom,
                            reveal: $reveal,
                            revealCreator: $revealCreator,
                            pickerOpen: $pickerOpen,
                            onOpenProfile: openProfile,
                            onSheet: present
                        )
                        .ignoresSafeArea()
                    }

                    LinearGradient(colors: [theme.media.base.opacity(0.5), theme.media.base.opacity(0)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 130)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)

                    HomeTopBar(onSearch: { path.append(.discover) },
                               onCreate: { app.startCreate(.normal, source: nil) })

                    if let creator = profile ?? revealCreator {
                        ProfileView(subject: .creator(creator), onClose: closeProfile,
                                    onMatch: { sheet = .match($0) },
                                    onPeople: { path.append(.people(creator, $0)) },
                                    isTopmost: path.isEmpty)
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

                    if let post = commentsPost {
                        CommentsPanel(post: post) { closeComments() }
                            .hidesTabBar()
                            .zIndex(3)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case let .people(owner, kind):
                    PeopleListView(owner: owner, kind: kind) { creator in
                        path.removeAll()
                        openProfile(creator)
                    }
                case .discover:
                    DiscoverView { post in
                        path.removeAll()
                        app.feed.select(.forYou)
                        app.feed.go(to: app.feed.posts.firstIndex(of: post) ?? 0, in: app.feed.posts)
                    } openProfile: { creator in
                        path.removeAll()
                        openProfile(creator)
                    }
                    .pageHeader("Discover")
                    .hidesTabBar()
                    .background(theme.colors.bg.ignoresSafeArea())
                }
            }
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
        app.tab == .home && app.feed.tab == .forYou && sheet == nil && commentsPost == nil && profile == nil
            && !pickerOpen && path.isEmpty && app.createRequest == nil && !app.assistantOpen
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

    private func present(_ s: FeedSheet) {
        if case let .comments(post) = s {
            withAnimation(.smooth(duration: 0.34)) { commentsPost = post }
        } else {
            sheet = s
        }
    }

    private func closeComments() {
        withAnimation(.smooth(duration: 0.34)) { commentsPost = nil }
    }

    private func closeProfile() {
        withAnimation(.smooth(duration: 0.34)) { profile = nil }
        app.feed.paused = false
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
        case let .comments(post): CommentsSheet(post: post) { self.sheet = nil }.ldSheet(height: 580)
        case let .remix(post): RemixSheet(post: post) { mode in
                self.sheet = nil
                app.startCreate(mode, source: post)
            }
        case let .share(post): ShareSheet(post: post) { self.sheet = .remix(post) }
        case let .match(creator): MatchSheet(creator: creator)
        }
    }

    private func handleDebugJump() {
        guard let jump = app.debugJump,
              [.comments, .match, .remix, .share, .profile, .profile2, .discover].contains(jump) else { return }
        app.debugJump = nil
        let first = app.feed.posts.first ?? MockData.posts[0]
        switch jump {
        case .comments: present(.comments(first))
        case .match: sheet = .match(first.creator)
        case .remix: sheet = .remix(first)
        case .share: sheet = .share(first)
        case .profile: profile = first.creator
        case .profile2: profile = MockData.ruwan
        case .discover: path.append(.discover)
        default: break
        }
    }
}

/// Search, the Blind date / For You segments and + across the top of Home,
/// in Liquid Glass over the media.
private struct HomeTopBar: View {
    let onSearch: () -> Void
    let onCreate: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var selection

    var body: some View {
        let feed = app.feed
        let fg = theme.media.fg
        // Blind date shows only the switch, as in the design.
        let sideButtons = feed.tab != .blindDate
        HStack {
            if sideButtons {
                GlassCircleButton(icon: .search, label: "Discover", action: onSearch)
            } else {
                Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
            }
            Spacer()
            HStack(spacing: 2) {
                ForEach(FeedTab.segments) { tab in
                    let on = feed.tab == tab
                    Button { withAnimation(.snappy(duration: 0.25)) { feed.select(tab) } } label: {
                        Text(tab.label)
                            .textStyle(on ? theme.type.feedTabSelected : theme.type.feedTab)
                            .foregroundStyle(fg)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background {
                                if on {
                                    Capsule().fill(fg.opacity(0.22))
                                        .matchedGeometryEffect(id: "segment", in: selection)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }
            .padding(3)
            .glassEffect(.regular, in: .capsule)
            .environment(\.colorScheme, .dark)
            Spacer()
            if sideButtons {
                GlassCircleButton(icon: .add, label: "Create a post", action: onCreate)
            } else {
                Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}
