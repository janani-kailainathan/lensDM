import SwiftUI

/// Sheets opened from the feed or a creator's profile.
enum FeedSheet: Identifiable {
    case comments(Post), remix(Post), share(Post), match(Creator), fit(Creator)

    var id: String {
        switch self {
        case let .comments(p): "comments-\(p.id)"
        case let .remix(p): "remix-\(p.id)"
        case let .share(p): "share-\(p.id)"
        case let .match(c): "match-\(c.handle)"
        case let .fit(c): "fit-\(c.handle)"
        }
    }
}

enum HomeRoute: Hashable { case discover, profile(Creator), post(Post), people(Creator, PeopleListView.Kind) }

/// Home tab: Blind date / For You over full-screen media, search (Discover)
/// on the left, + (Create) on the right. A creator's profile is pushed, as
/// any iOS page is (swipe left on a post, or tap the avatar).
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    @State private var path: [HomeRoute] = []
    @State private var sheet: FeedSheet?
    /// True while a profile is open from the feed, which pauses it.
    @State private var pausedForProfile = false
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
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case let .profile(creator):
                    ProfileView(subject: .creator(creator),
                                onMatch: { sheet = .match($0) },
                                onPeople: { path.append(.people(creator, $0)) },
                                onPost: { path.append(.post($0)) },
                                isTopmost: path.last == .profile(creator))
                case let .post(post):
                    PostPage(post: post, openPerson: authorAction(post.creator)).hidesTabBar()
                case let .people(owner, kind):
                    PeopleListView(owner: owner, kind: kind) { creator in openProfile(creator) }
                case .discover where app.isLive:
                    LiveDiscoverView(openPost: { path.append(.post($0)) }, openProfile: openProfile)
                        .pageHeader(tr("Discover"))
                case .discover:
                    DiscoverView { post in
                        path.removeAll()
                        app.feed.select(.forYou)
                        app.feed.go(to: app.feed.posts.firstIndex(of: post) ?? 0, in: app.feed.posts)
                    } openProfile: { creator in
                        openProfile(creator)
                    }
                    .pageHeader("Discover")
                    .background(theme.colors.bg.ignoresSafeArea())
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .sheetThemed(themeStore.theme)
                .toastHost()
        }
        .task(id: tickerKey) { await runTicker() }
        .playsSound(currentSound, while: tickerKey && !app.feed.paused)
        .task { await app.feed.start() }
        .onChange(of: overlayOpen, initial: true) { _, open in app.homeOverlayOpen = open }
        .onChange(of: path.isEmpty) { _, empty in
            if empty && pausedForProfile {
                pausedForProfile = false
                app.feed.paused = false
            }
        }
        .onAppear(perform: handleDebugJump)
        .onChange(of: app.linked, initial: true) { _, route in
            guard let route else { return }
            app.linked = nil
            sheet = nil
            if case let .profile(creator) = route { openProfile(creator) } else { path.append(route) }
        }
    }

    // MARK: Playback

    private var overlayOpen: Bool { !path.isEmpty }

    private var tickerKey: Bool {
        app.tab == .home && app.feed.tab == .forYou && sheet == nil
            && !pickerOpen && path.isEmpty && app.createRequest == nil
    }

    private var currentSound: URL? {
        let feed = app.feed, posts = feed.list(follows: app.follows)
        return posts.indices.contains(feed.index) ? posts[feed.index].audio : nil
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

    /// Nothing on the way from the author's own profile.
    private func authorAction(_ creator: Creator) -> ((Creator) -> Void)? {
        let cameFrom = path.contains { if case let .profile(c) = $0 { c.handle == creator.handle } else { false } }
        return cameFrom ? nil : { openProfile($0) }
    }

    private func openProfile(_ creator: Creator) {
        if app.isLive, app.isMe(creator) {
            revealCreator = nil
            reveal = 0
            app.tab = .me
            return
        }
        if path.isEmpty && !app.feed.paused {
            app.feed.paused = true
            pausedForProfile = true
        }
        revealCreator = nil
        reveal = 0
        path.append(.profile(creator))
    }

    private func present(_ s: FeedSheet) {
        sheet = s
    }

    @ViewBuilder
    private func sheetContent(_ sheet: FeedSheet) -> some View {
        switch sheet {
        case let .comments(post): CommentsSheet(post: post) { self.sheet = nil }
        case let .remix(post): RemixSheet(post: post) { mode in
                self.sheet = nil
                app.startCreate(mode, source: post)
            }
        case let .share(post): SystemShareSheet(post: post).presentationDetents([.medium, .large]).ignoresSafeArea()
        case let .match(creator): MatchSheet(creator: creator)
        case let .fit(creator):
            if let fit = app.fit(with: creator) {
                CompatibilityView(creator: creator, compatibility: fit) {
                    self.sheet = nil
                    openProfile(creator)
                }
            } else {
                AddBirthDetailsSheet(creator: creator) {
                    self.sheet = nil
                    openProfile(creator)
                }
            }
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
        case .profile: openProfile(first.creator)
        case .profile2: openProfile(MockData.ruwan)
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
                GlassCircleButton(icon: .search, label: tr("Discover"), action: onSearch)
            } else {
                Color.clear.frame(width: 44, height: 44).allowsHitTesting(false)
            }
            Spacer()
            // Blind date comes after launch, so real accounts have one feed.
            if !app.isLive { HStack(spacing: 2) {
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
            .environment(\.colorScheme, .dark) }
            Spacer()
            if sideButtons {
                GlassCircleButton(icon: .add, label: tr("Create a post"), action: onCreate)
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
