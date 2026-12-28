import SwiftUI

/// A creator's profile, or the user's own (Me tab): a short cover under the
/// system navigation bar, the person centred under it, an info card, and
/// their posts.
struct ProfileView: View {
    enum Subject { case creator(Creator), me }

    private enum Tab: String, CaseIterable {
        case videos, photos, liked, saved
        var symbol: String {
            switch self {
            case .videos: "play.rectangle"
            case .photos: "photo.on.rectangle"
            case .liked: "heart"
            case .saved: "bookmark"
            }
        }
        var label: String {
            switch self {
            case .videos: tr("Videos")
            case .photos: tr("Photos")
            case .liked: tr("Likes")
            case .saved: tr("Saved posts")
            }
        }
    }

    let subject: Subject
    var onMatch: ((Creator) -> Void)?
    var onSettings: (() -> Void)?
    var onEdit: (() -> Void)?
    var onVerify: (() -> Void)?
    /// Opens the list behind a stat (followers, interests…).
    var onPeople: ((PeopleListView.Kind) -> Void)?
    /// Opens a real post.
    var onPost: ((Post) -> Void)?
    /// False while another screen is pushed on top, so the status bar
    /// follows that screen instead of this cover.
    var isTopmost = true
    var initialTab: String?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var tab: Tab = .videos
    @State private var scrolled = false
    @State private var coverID = UUID()

    private var isMe: Bool { if case .me = subject { true } else { false } }
    private var creator: Creator? { if case let .creator(c) = subject { person?.creator ?? c } else { nil } }

    // Real people
    @State private var person: Person?
    @State private var posts: [Post] = []
    @State private var nextPosts: String?
    @State private var postsLoaded = false
    /// myPostCount when the posts were loaded.
    @State private var loadedCount = 0
    @State private var problem: String?
    // The user's own private tabs
    @State private var likes = PostList { try await $0.likedPosts(after: $1) }
    @State private var saves = PostList { try await $0.savedPosts(after: $1) }
    @State private var action: SafetyActions.Action?
    @State private var fit: Fit = .loading
    @State private var showsFit = false
    @State private var confirmsUnmatch = false
    /// Whether the person was loaded as a match, so with the full name.
    @State private var loadedMatched = false

    private enum Fit { case loading, needsMine, needsTheirs, failed, known(Compatibility) }

    private var isMatched: Bool { creator.map { app.inbox.match(with: $0) != nil } ?? false }
    /// Someone the user could marry, so with compatibility and interests.
    private var fitsMe: Bool { person.map { app.fitsPreference($0.creator) } ?? false }

    /// Changes whenever the comparison would.
    private var fitKey: String {
        let h = app.horoscope
        return "\(person?.creator.handle ?? "") \(fitsMe) \(app.hasChart) \(h.dateOfBirth) \(h.timeOfBirth) \(h.placeOfBirth)"
    }

    private func loadFit() async {
        guard fitsMe, let social = app.services.social, let id = profileID else { return }
        do {
            fit = .known(try await social.compatibility(with: id))
        } catch is CancellationError {
        } catch let error as APIError where error.code == "birth_details_required" {
            fit = .needsMine
        } catch let error as APIError where error.code == "no_horoscope" {
            fit = .needsTheirs
        } catch {
            fit = .failed
        }
    }
    @Environment(\.dismiss) private var dismiss

    /// Whether this is on the server, rather than a sample person.
    private var isLive: Bool { isMe ? app.isLive : creator?.profileID != nil }
    private var profileID: String? { isMe ? app.me.id : creator?.profileID }

    private func load() async {
        guard isLive, let social = app.services.social, let id = profileID else { return }
        do {
            async let page = social.posts(by: id)
            if isMe {
                if let mine = try? await social.person(id).creator { app.showFollows(followers: mine.followers, following: mine.following) }
            } else {
                let p = try await social.person(id)
                person = p
                loadedMatched = isMatched
                if p.isFollowed { app.follows.insert(p.creator.handle) } else { app.follows.remove(p.creator.handle) }
                if p.isMuted { app.muted.insert(p.creator.handle) } else { app.muted.remove(p.creator.handle) }
            }
            let first = try await page
            app.feed.learn(first)
            posts = first.posts
            nextPosts = first.next
            // Posts made on another phone count too.
            if isMe, first.next == nil { app.myPostCount = first.posts.filter { !$0.isHidden }.count }
            postsLoaded = true
            loadedCount = app.myPostCount
            problem = nil
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let social = app.services.social, let id = profileID, let cursor = nextPosts,
              let page = try? await social.posts(by: id, after: cursor), nextPosts == cursor else { return }
        app.feed.learn(page)
        nextPosts = page.next
        posts += page.posts
    }

    /// The private list in front.
    private var list: PostList? {
        guard isLive, isMe else { return nil }
        return switch tab { case .liked: likes; case .saved: saves; default: nil }
    }
    /// Changes when that list should be loaded again: not while another tab or page is in front.
    private var listKey: String? {
        guard list != nil, isTopmost, app.tab == .me else { return nil }
        return "\(tab) \(tab == .liked ? app.feed.likeChanges : app.feed.saveChanges) \(app.blocks)"
    }

    private func loadList() async {
        if let list, let key = listKey { await list.load(app, for: key) }
    }

    var body: some View {
        let c = theme.colors
        GeometryReader { geo in
            ZStack(alignment: .top) {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        // Runs up under the navigation bar.
                        cover(height: geo.safeAreaInsets.top + 50)
                        header
                            .padding(.horizontal, 16)
                            .padding(.top, -58)
                            .padding(.bottom, 16)
                        infoCard
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                        Section {
                            if let list { privateGrid(list) } else if isLive { postGrid } else { tabContent }
                        } header: {
                            // Nobody sees what other real people like or save.
                            if !isLive || isMe { tabBar.padding(.top, scrolled ? geo.safeAreaInsets.top : 0) }
                        }
                    }
                    .padding(.bottom, 100)
                }
                .scrollIndicators(.hidden)
                .scrollEdgeEffectHidden(true, for: .top)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 150 } action: { _, new in
                    withAnimation(.easeOut(duration: 0.2)) { scrolled = new }
                }
                .ignoresSafeArea(edges: .top)
            }
            .background(c.bg.ignoresSafeArea())
        }
        // The system navigation bar: back (when pushed), the name once the
        // header has scrolled away, and Settings or More on the right.
        .navigationTitle(scrolled ? (creator?.name ?? app.me.name) : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isMe {
                    Button("Settings", systemImage: Icon.settings.rawValue) { onSettings?() }
                } else if isLive {
                    Menu("More options", systemImage: Icon.moreHoriz.rawValue) {
                        if isMatched { Button("Unmatch", systemImage: "heart.slash") { confirmsUnmatch = true } }
                        SafetyMenuItems(isMine: false, link: creator?.profileID.map { .profile($0) }, creator: creator, action: $action)
                    }
                } else if let creator {
                    Button("More options", systemImage: Icon.moreHoriz.rawValue) {
                        app.showToast("Block, report or share @\(creator.handle)")
                    }
                }
            }
        }
        .modifier(SafetyActions(creator: creator ?? MockData.amaya, action: $action) { dismiss() })
        // Again only after posting or deleting, so coming back from a post
        // keeps the place in a long list.
        .task(id: "\(isTopmost) \(app.myPostCount) \(isMatched)") {
            guard isTopmost, !postsLoaded || (isMe && loadedCount != app.myPostCount) || (!isMe && loadedMatched != isMatched) else { return }
            await load()
        }
        .task(id: listKey) { if listKey != list?.loaded { await loadList() } }
        .task(id: fitKey) { await loadFit() }
        .sheet(isPresented: $showsFit) {
            if case let .known(all) = fit, let creator {
                CompatibilityView(creator: creator, compatibility: app.chosen(all), summary: person?.summary)
                    .sheetThemed(theme).toastHost()
            } else if let creator {
                AddBirthDetailsSheet(creator: creator).sheetThemed(theme)
            }
        }
        .alert("Unmatch \(creator?.firstName ?? "")?", isPresented: $confirmsUnmatch) {
            Button("Cancel", role: .cancel) {}
            Button("Unmatch", role: .destructive) { Task { if let creator { await app.unmatch(creator) } } }
        } message: {
            Text("The match ends for both of you.")
        }
        .onAppear {
            if let initialTab, let t = Tab(rawValue: initialTab) { tab = t }
        }
        // White status bar text over the dark cover; normal once scrolled.
        .onChange(of: !scrolled && isTopmost, initial: true) { _, under in app.setCover(coverID, underStatusBar: under) }
        .onDisappear { app.setCover(coverID, underStatusBar: false) }
    }

    // MARK: Header

    private var shareGlyph: some View {
        Image(.iosShare).font(.system(size: 17, weight: .medium)).foregroundStyle(theme.colors.fg)
            .frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.colors.fill))
    }

    private var tint: PlaceholderTint { creator?.tint ?? app.me.tint }

    /// The cover, from the top of the screen: the person's colour fading
    /// into the page.
    private func cover(height: CGFloat) -> some View {
        LinearGradient(stops: [.init(color: Color(hex: tint.a), location: 0),
                               .init(color: Color(hex: tint.a), location: 0.28),
                               .init(color: theme.colors.bg, location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            .accessibilityHidden(true)
    }

    private var verified: Bool { creator?.isVerified ?? (app.verification.status == .verified) }

    private var header: some View {
        let c = theme.colors
        let featured = creator?.isFeatured ?? false
        return VStack(spacing: 14) {
            Avatar(initial: creator?.initial ?? app.me.initial, tint: Color(hex: tint.a), size: 92,
                   photo: isMe ? app.me.photos.first?.url : creator?.photo)
                .padding(4)
                .background(Circle().fill(c.bg))
                .overlay { if featured { Circle().strokeBorder(c.gold, lineWidth: 2.5).padding(1) } }

            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Text(creator?.name ?? app.me.name).font(.system(size: 22, weight: .bold)).tracking(-0.22)
                        .foregroundStyle(c.fg).lineLimit(1)
                    if verified {
                        Image(.verified).font(.system(size: 18)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                    }
                    if featured {
                        Image(.star).font(.system(size: 18)).foregroundStyle(c.gold).accessibilityLabel("Featured")
                    }
                }
                Text("@\(creator?.handle ?? app.me.handle)").textStyle(theme.type.label).foregroundStyle(c.mut)
                if isLive, !verified, !isMe {
                    Label("Not verified", systemImage: "exclamationmark.shield").textStyle(theme.type.label).foregroundStyle(c.warn)
                }
                if !details.isEmpty {
                    Text(details).textStyle(theme.type.label).monospacedDigit().foregroundStyle(c.mut)
                }
            }

            HStack(spacing: 0) {
                ForEach(stats, id: \.label) { stat in
                    Button { if let kind = stat.kind { onPeople?(kind) } } label: {
                        VStack(spacing: 1) {
                            Text(stat.value).textStyle(theme.type.stat).monospacedDigit().foregroundStyle(c.fg)
                            Text(stat.label).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: 112)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Not .disabled: that would dim Posts, which the design doesn't.
                    .allowsHitTesting(stat.kind != nil && onPeople != nil)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity)

            let bio = creator?.bio ?? app.me.bio
            if !bio.isEmpty {
                Text(bio)
                    .textStyle(theme.type.label)
                    .foregroundStyle(c.fg)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            HStack(spacing: 8) {
                mainAction
                if isLive, isMe, let id = app.me.id {
                    ShareLink(item: SharedLink.profile(id).url) { shareGlyph }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Share profile")
                }
                if !isLive { Button {
                    let handle = creator?.handle ?? app.me.handle
                    UIPasteboard.general.string = "https://lensdm.com/@\(handle)"
                    app.showToast("Copied lensdm.com/@\(handle)")
                } label: {
                    shareGlyph
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share profile") }
            }
            .padding(.top, 2)
        }
    }

    private var details: String {
        if let person { return person.summary }
        if let creator {
            guard let f = app.feed.facts(for: creator) else { return "" }
            return f.summary
        }
        let age = Calendar.current.dateComponents([.year], from: app.horoscope.dateOfBirth, to: .now).year ?? 0
        return ["\(age)", app.me.city, app.me.job].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var stats: [(value: String, label: String, kind: PeopleListView.Kind?)] {
        if isLive {
            let (posts, followers, following) = isMe
                ? (app.myPostCount, app.me.followers, app.me.following)
                : (person?.postCount ?? 0, creator?.followers ?? 0, creator?.following ?? 0)
            return [(Format.compact(posts), tr("Posts"), nil), (Format.compact(followers), tr("Followers"), isMe ? .followers : nil),
                    (Format.compact(following), tr("Following"), isMe ? .following : nil)] // only their owner sees who
        }
        if creator != nil {
            return [("12", "Posts", nil),
                    (Format.compact(creator?.followers ?? 0), "Followers", .followers),
                    (Format.compact(creator?.following ?? 0), "Following", .following)]
        }
        let inbox = app.inbox
        let interestedInMe = inbox.interests.filter { $0.direction == .received && $0.status != .declined }.count
        let mine = inbox.interests.filter { $0.direction == .sent && $0.status != .declined }.count
        return [("\(app.myPostCount)", tr("Posts"), nil), ("\(interestedInMe)", tr("Interested in me"), .interestedInMe),
                ("\(mine)", tr("My interests"), .myInterests)]
    }

    /// Edit profile for the user; Send interest (and its later states) for
    /// someone who fits their preference; Follow for everyone else.
    @ViewBuilder
    private var mainAction: some View {
        let c = theme.colors
        if let creator {
            if fitsMe {
                let following = app.isFollowing(creator)
                RequestButton(creator: creator)
                Button { app.toggleFollow(creator) } label: {
                    Image(systemName: following ? Icon.check.rawValue : Icon.personAdd.rawValue)
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(c.fg)
                        .frame(width: 44, height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.fill))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(following ? "Unfollow" : "Follow")
            } else if !isLive, app.fitsPreference(creator) {
                InterestButton(creator: creator)
                    .buttonStyle(.ld(.primary, size: .compact))
            } else {
                let following = app.isFollowing(creator)
                Button { app.toggleFollow(creator) } label: {
                    Label(following ? "Following" : "Follow", systemImage: following ? Icon.check.rawValue : Icon.personAdd.rawValue)
                }
                .buttonStyle(.ld(following ? .tonal : .primary, size: .compact))
            }
        } else {
            Button { onEdit?() } label: {
                Label("Edit profile", systemImage: Icon.edit.rawValue)
            }
            .buttonStyle(.ld(.tonal, size: .compact))
            .foregroundStyle(c.fg)
        }
    }

    // MARK: Info card

    @ViewBuilder
    private var infoCard: some View {
        let c = theme.colors
        if let person {
            if fitsMe || !person.facts.isEmpty {
                GroupedSection(separatorInset: 58) {
                    if fitsMe {
                        fitRow
                        infoRow(symbol: "slider.horizontal.3", tone: .neutral, label: tr("Your preferences"),
                                value: person.creator.fits ? tr("Fits") : tr("Doesn't fit"))
                    }
                    ForEach(person.facts, id: \.name) { fact in
                        infoRow(symbol: Self.symbols[fact.name], tone: .brand, label: tr(word: fact.name), value: tr(word: fact.value))
                    }
                }
            }
        } else if let creator {
            if let f = app.feed.facts(for: creator) {
                GroupedSection(separatorInset: 58) {
                    if app.fitsPreference(creator), let r = app.feed.report(for: creator) {
                        Button { onMatch?(creator) } label: {
                            infoRow(glyph: AnyView(VennGlyph(lineWidth: 1.8).frame(width: 18, height: 12)),
                                    tone: .brand, label: r.label,
                                    sub: "Porondam \(r.porondamTotal)/20 · Thirukanitham \(r.poruthamTotal)/10",
                                    value: "\(r.percent)%", valueColor: r.percent >= 75 ? c.ok : c.fg, chevron: true)
                        }
                        .buttonStyle(.plain)
                    }
                    infoRow(symbol: "person.3.fill", tone: .brand, label: "Community", value: f.community)
                    infoRow(symbol: "star.fill", tone: .gold, label: "Star · Rasi", value: "\(f.star) · \(f.rasi)")
                    infoRow(symbol: "number", tone: .verified, label: "Life path", value: "\(f.lifePath)")
                }
            }
        } else {
            let names = app.systemNames
            GroupedSection(separatorInset: 58) {
                Button { app.openMyChart() } label: {
                    infoRow(symbol: "cloud.moon.fill", tone: .gold, label: tr("My horoscope"),
                            sub: names.joined(separator: " · "), value: app.isNonBeliever ? "" : app.hasChart ? tr(word: app.myChart.star) : tr("Add"), chevron: true)
                }
                .buttonStyle(.plain)
                Button { onVerify?() } label: {
                    let status = app.verification.status
                    infoRow(symbol: status == .verified ? Icon.verified.rawValue : "person.text.rectangle.fill",
                            tone: status == .verified ? .verified : .warning,
                            label: tr("Verification"),
                            value: status.label,
                            chevron: true)
                }
                .buttonStyle(.plain)
                infoRow(symbol: "person.3.fill", tone: .brand, label: tr("Community"), value: app.me.community.isEmpty ? tr("Not set") : tr(word: app.me.community))
            }
        }
    }

    private func infoRow(symbol: String? = nil, glyph: AnyView? = nil, tone: Tone, label: String, sub: String? = nil,
                         value: String, valueColor: Color? = nil, chevron: Bool = false) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            if let glyph {
                glyph.foregroundStyle(c.onTone(tone)).frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(c.tone(tone)))
            } else if let symbol {
                SettingsIcon(systemName: symbol, tone: tone)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label).textStyle(theme.type.body).foregroundStyle(c.fg).rowText()
                if let sub, !sub.isEmpty {
                    Text(sub).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            Text(value)
                .textStyle(theme.type.body)
                .fontWeight(valueColor == nil ? .regular : .semibold)
                .foregroundStyle(valueColor ?? c.mut)
                .rowText().multilineTextAlignment(.trailing)
            if chevron {
                Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(c.mut.opacity(0.6))
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private static let symbols = ["Community": "person.3.fill", "Mother tongue": "character.bubble.fill",
                                  "Education": "graduationcap.fill", "Height": "ruler.fill"]

    // MARK: Compatibility

    @ViewBuilder
    private var fitRow: some View {
        if !app.isNonBeliever { knownFitRow }
    }

    @ViewBuilder
    private var knownFitRow: some View {
        let symbol = "heart.text.square.fill", label = tr("Compatibility")
        switch fit {
        case .loading:
            infoRow(symbol: symbol, tone: .gold, label: label, value: "…")
        case .needsMine:
            Button { showsFit = true } label: {
                infoRow(symbol: symbol, tone: .gold, label: label, sub: tr("Needs your birth details"), value: tr("Add"), chevron: true)
            }
            .buttonStyle(.plain)
        case .needsTheirs:
            infoRow(symbol: symbol, tone: .gold, label: label, sub: tr("\(person?.creator.firstName ?? "") gave no birth details"), value: "")
        case .failed:
            Button { Task { await loadFit() } } label: {
                infoRow(symbol: symbol, tone: .gold, label: label, sub: tr("Couldn't be loaded"), value: tr("Try again"))
            }
            .buttonStyle(.plain)
        case let .known(all):
            Button { showsFit = true } label: {
                infoRow(symbol: symbol, tone: .gold, label: label,
                        sub: app.chosen(all).results.filter { !$0.isUnsupported }.map { "\($0.system.name) \($0.scoreText)" }.joined(separator: " · "),
                        value: "", chevron: true)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Real posts

    @ViewBuilder
    private var postGrid: some View {
        if let problem, !postsLoaded {
            VStack(spacing: 4) {
                empty("wifi.exclamationmark", problem)
                Button("Try again") { Task { await load() } }.buttonStyle(.ld(.tonal, size: .compact, fullWidth: false))
            }
        } else if !postsLoaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 48)
        } else if posts.isEmpty {
            empty("photo.on.rectangle", isMe ? tr("Your posts will appear here.") : tr("No posts yet."))
        } else {
            thumbnails(posts, more: loadMore)
        }
    }

    @ViewBuilder
    private func privateGrid(_ list: PostList) -> some View {
        if let problem = list.problem, list.loaded == nil {
            VStack(spacing: 4) {
                empty("wifi.exclamationmark", problem)
                Button("Try again") { Task { await loadList() } }.buttonStyle(.ld(.tonal, size: .compact, fullWidth: false))
            }
        } else if list.loaded == nil {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 48)
        } else if list.posts.isEmpty {
            empty(tab.symbol, tab == .liked ? tr("Posts you like will appear here. Only you can see them.")
                                            : tr("Posts you save will appear here. Only you can see them."))
        } else {
            thumbnails(list.posts) { await list.loadMore(app) }
        }
    }

    private func thumbnails(_ posts: [Post], more: @escaping () async -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(Array(posts.enumerated()), id: \.element.id) { i, post in
                Button { onPost?(post) } label: { thumbnail(post) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Post \(i + 1)")
                    .task { if i == posts.count - 1 { await more() } }
            }
        }
        .padding(.top, 2)
    }

    private func thumbnail(_ post: Post) -> some View {
        Color.clear
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if case let .photos(photos) = post.media, let first = photos.first { MediaView(source: first) }
            }
            .clipped()
            .overlay(alignment: .topTrailing) {
                if post.media.photoCount > 1 {
                    Image(systemName: "square.on.square.fill").font(.system(size: 12)).foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 2).padding(6)
                }
            }
            .contentShape(Rectangle())
    }

    // MARK: Tabs

    /// Real accounts have photo posts only.
    private var tabs: [Tab] { isLive ? [.photos, .liked, .saved] : [.videos, .photos, .liked] }
    private var selectedTab: Tab { isLive && tab == .videos ? .photos : tab }

    private var tabBar: some View {
        let c = theme.colors
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { key in
                let on = selectedTab == key
                Button { tab = key } label: {
                    Image(systemName: on ? key.symbol + ".fill" : key.symbol)
                        .font(.system(size: 20))
                        .foregroundStyle(on ? c.fg : c.mut)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .overlay(alignment: .bottom) { Rectangle().fill(on ? c.fg : .clear).frame(height: 1.5) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(key.label)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .background(c.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 0.5) }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .videos:
            let count = isMe ? app.myPostCount : 12
            if count == 0 {
                empty("video", tr("Your videos will appear here."))
            } else {
                grid(count: count, offset: 0, icon: .play, newFirst: isMe && app.lastPostIsNew)
            }
        case .photos:
            if isMe && app.isLive {
                empty("photo", tr("Your photo posts will appear here."))
            } else {
                grid(count: isMe ? 3 : 6, offset: 2, icon: .favorite, newFirst: false)
            }
        case .saved: EmptyView() // real accounts only
        case .liked:
            if isMe && app.isLive {
                empty("heart", tr("Posts you like will appear here."))
            } else if isMe {
                grid(count: 4, offset: 5, icon: .favorite, newFirst: false)
            } else {
                empty("lock", "\(creator?.firstName ?? "Their")'s likes are private.")
            }
        }
    }

    private func empty(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30))
            Text(text).textStyle(theme.type.body).multilineTextAlignment(.center)
        }
        .foregroundStyle(theme.colors.mut)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40).padding(.vertical, 48)
    }

    private func grid(count: Int, offset: Int, icon: Icon, newFirst: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let j = i + offset
                let views = isMe ? (i + 1) * 137 : ((j * 7919) % 900 + 40) * (creator?.handle == "thara.dance" ? 3200 : 420)
                Stripes(a: Color(hex: j % 2 == 1 ? tint.a : tint.b), b: theme.media.base, width: CGFloat(10 + (j % 3) * 3))
                    .aspectRatio(3 / 4, contentMode: .fill)
                    .overlay(alignment: .topLeading) {
                        if newFirst && i == 0 {
                            Text("New").textStyle(theme.type.badge)
                                .foregroundStyle(theme.colors.pfg)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Capsule().fill(theme.colors.pri))
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 2) {
                            Image(icon).font(.system(size: 11))
                            Text(Format.compact(views)).textStyle(theme.type.caption).monospacedDigit()
                        }
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                        .padding(6)
                    }
                    .accessibilityElement()
                    .accessibilityLabel("\(tab == .videos ? "Video" : "Post"), \(Format.compact(views)) \(icon == .play ? "views" : "likes")")
            }
        }
        .padding(.top, 2)
    }
}

/// The Me tab: the user's own profile; Edit profile and Settings push on top.
struct MeView: View {
    enum Route: Hashable { case edit, settings, people(PeopleListView.Kind), post(Post), profile(Creator) }

    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @State private var path: [Route] = []
    @State private var showVerify = false
    @State private var showType = false

    var body: some View {
        NavigationStack(path: $path) {
            ProfileView(subject: .me,
                        onSettings: { path.append(.settings) },
                        onEdit: { path.append(.edit) },
                        onVerify: { showVerify = true },
                        onPeople: { path.append(.people($0)) },
                        onPost: { path.append(.post($0)) },
                        isTopmost: path.isEmpty)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .edit: EditProfileView(onVerify: { showVerify = true })
                    case .settings: SettingsView(onEdit: { path.append(.edit) }, onVerify: { showVerify = true })
                    case let .people(kind):
                        if app.isLive {
                            FollowListView(list: kind == .followers ? .followers : .following) { path.append(.profile($0)) }
                        } else {
                            PeopleListView(owner: nil, kind: kind)
                        }
                    case let .post(post):
                        PostPage(post: post, openPerson: path.contains(.profile(post.creator)) ? nil : { path.append(.profile($0)) }).hidesTabBar()
                    case let .profile(creator):
                        ProfileView(subject: .creator(creator), onPost: { path.append(.post($0)) },
                                    isTopmost: path.last == .profile(creator))
                    }
                }
                .onChange(of: path) { old, new in
                    if old.contains(.edit) && !new.contains(.edit) { app.revertUnsavedProfile() }
                }
        }
        .sheet(isPresented: $showVerify) {
            NavigationStack {
                Group {
                    if app.isLive {
                        LiveIDCheck(inSheet: true) { showVerify = false }
                    } else {
                        IDCheckStep(inSheet: true) { showVerify = false }
                    }
                }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { showVerify = false } }
                    }
            }
            .sheetThemed(themeStore.theme)
            .toastHost()
        }
        .sheet(isPresented: $showType) {
            TypeSpecimenView().sheetThemed(themeStore.theme)
        }
        .onAppear {
            if app.pendingMeTab == "details" { path = [.edit] }
            if app.pendingMeTab == "verify" { showVerify = true }
            app.pendingMeTab = nil
            switch app.debugJump {
            case .medetails: path = [.edit]
            case .settings: path = [.settings]
            case .people: path = [.people(.interestedInMe)]
            case .type: showType = true
            default: break
            }
            if app.debugJump != nil { app.debugJump = nil }
        }
    }
}
