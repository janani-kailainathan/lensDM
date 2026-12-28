import SwiftUI

/// A creator's profile, or the user's own (Me tab): the photo with the main
/// button on its edge, the name beside it, three numbers, and tabs for the
/// biodata and the posts.
struct ProfileView: View {
    enum Subject { case creator(Creator), me }

    private enum Tab: String, CaseIterable {
        case biodata, videos, photos, liked, saved
        var symbol: String {
            switch self {
            case .biodata: "person.text.rectangle"
            case .videos: "play.rectangle"
            case .photos: "photo.on.rectangle"
            case .liked: "heart"
            case .saved: "bookmark"
            }
        }
        var label: String {
            switch self {
            case .biodata: tr("Biodata")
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
    /// Opens the list behind a number, on the user's own profile.
    var onPeople: ((PeopleListView.Kind) -> Void)?
    /// Opens a real post.
    var onPost: ((Post) -> Void)?
    /// False while another screen is pushed on top.
    var isTopmost = true
    var initialTab: String?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var tab: Tab = .biodata
    @State private var scrolled = false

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
    @State private var showsPhotos = false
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
            if !isMe {
                let p = try await social.person(id)
                person = p
                loadedMatched = isMatched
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
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                header.padding(.horizontal, 16).padding(.bottom, 8)
                Section {
                    if tab == .biodata {
                        biodata
                    } else if let list {
                        privateGrid(list)
                    } else if isLive {
                        postGrid
                    } else {
                        tabContent
                    }
                } header: { tabBar }
            }
            .padding(.bottom, 100)
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 60 } action: { _, new in
            withAnimation(.easeOut(duration: 0.2)) { scrolled = new }
        }
        .background(c.bg.ignoresSafeArea())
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
                        if isMatched { Button("Unmatch", systemImage: "person.fill.xmark") { confirmsUnmatch = true } }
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
        // The numbers change with an interest.
        .onChange(of: creator.map { app.interestState(with: $0) }) {
            guard person != nil, let social = app.services.social, let id = profileID else { return }
            Task { if let p = try? await social.person(id) { person = p } }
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
        .fullScreenCover(isPresented: $showsPhotos) { ProfilePhotosPage(photos: photos) }
        .onAppear {
            if let initialTab, let t = Tab(rawValue: initialTab) { tab = t }
        }
        .onChange(of: app.showsMyPosts, initial: true) { _, shows in
            guard shows, isMe else { return }
            app.showsMyPosts = false
            tab = isLive ? .photos : .videos
        }
    }

    // MARK: Header

    private var tint: PlaceholderTint { creator?.tint ?? app.me.tint }
    private var verified: Bool { creator?.isVerified ?? (app.verification.status == .verified) }
    private var photos: [URL] { isMe ? app.me.photos.map(\.url) : person?.photos ?? creator?.photo.map { [$0] } ?? [] }

    private var header: some View {
        let c = theme.colors
        let bio = creator?.bio ?? app.me.bio
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                photo
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(creator?.name ?? app.me.name).font(.system(size: 23, weight: .bold))
                            .foregroundStyle(c.fg).lineLimit(1).minimumScaleFactor(0.7)
                        if verified {
                            Image(.verified).font(.system(size: 18)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                        }
                        if creator?.isFeatured == true {
                            Image(.star).font(.system(size: 17)).foregroundStyle(c.gold).accessibilityLabel("Featured")
                        }
                    }
                    Text("@\(creator?.handle ?? app.me.handle)").textStyle(theme.type.label).foregroundStyle(c.mut)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if !details.isEmpty {
                        Text(details).textStyle(theme.type.label).monospacedDigit().foregroundStyle(c.fg).lineLimit(2)
                    }
                    if isLive, !verified, !isMe {
                        Label("Not verified", systemImage: "exclamationmark.shield").textStyle(theme.type.label).foregroundStyle(c.warn)
                    }
                    if let creator, app.interestState(with: creator) == .received {
                        Text("Is interested in you").textStyle(theme.type.labelStrong).foregroundStyle(c.pri)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                side
            }
            if !bio.isEmpty {
                Text(bio).textStyle(theme.type.body).foregroundStyle(c.fg).fixedSize(horizontal: false, vertical: true)
            }
            numbers
        }
    }

    /// Opens all photos. On its edge: Edit profile for the user, and Send
    /// interest (with its later states) for someone who fits their preference.
    private var photo: some View {
        let avatar = Avatar(initial: creator?.initial ?? app.me.initial, tint: Color(hex: tint.a), size: 98,
                            ring: creator?.isFeatured == true ? theme.colors.gold : nil, ringWidth: 2.5, photo: photos.first)
        return Group {
            if photos.isEmpty {
                avatar
            } else {
                Button { showsPhotos = true } label: { avatar }
                    .buttonStyle(.plain)
                    .accessibilityLabel("See photos")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Group {
                if let creator {
                    if fitsMe {
                        RequestButton(creator: creator, style: .photo)
                    } else if !isLive, app.fitsPreference(creator) {
                        InterestButton(creator: creator, style: .photo)
                    }
                } else {
                    PhotoBadge(icon: .edit, label: tr("Edit profile"), prominent: false) { onEdit?() }
                }
            }
            .offset(x: 9, y: 5)
        }
    }

    /// Right of the name: how well they match, or Share for the user.
    @ViewBuilder
    private var side: some View {
        if isMe {
            if isLive, let id = app.me.id {
                ShareLink(item: SharedLink.profile(id).url) { shareGlyph }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share profile")
            } else if !isLive {
                Button {
                    UIPasteboard.general.string = "https://lensdm.com/@\(app.me.handle)"
                    app.showToast("Copied lensdm.com/@\(app.me.handle)")
                } label: { shareGlyph }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Share profile")
            }
        } else if isLive {
            if fitsMe, !app.isNonBeliever { score }
        } else if let creator, app.fitsPreference(creator), let r = app.feed.report(for: creator) {
            Button { onMatch?(creator) } label: {
                ScoreRing(text: "\(r.percent)%", fraction: Double(r.percent) / 100, color: r.percent >= 75 ? theme.colors.ok : theme.colors.pri)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(r.label), \(r.percent) percent" as String)
        }
    }

    private var shareGlyph: some View {
        Image(.iosShare).font(.system(size: 18, weight: .medium)).foregroundStyle(theme.colors.fg)
            .frame(width: 46, height: 46)
            .background(Circle().fill(theme.colors.pop))
            .contentShape(Circle())
    }

    /// The score in the first system the user chose; opens the match page.
    @ViewBuilder
    private var score: some View {
        let label = tr("Compatibility")
        switch fit {
        case .loading:
            ScoreRing(text: "…").accessibilityHidden(true)
        case .needsMine:
            Button { showsFit = true } label: { ScoreRing(symbol: "plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(tr("Needs your birth details"))" as String)
        case .needsTheirs:
            let text = tr("\(creator?.firstName ?? "") gave no birth details")
            Button { app.showToast(text) } label: { ScoreRing(text: "–") }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(text)" as String)
        case .failed:
            Button { Task { await loadFit() } } label: { ScoreRing(symbol: "arrow.clockwise") }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(tr("Couldn't be loaded"))" as String)
        case let .known(all):
            if let main = app.chosen(all).main {
                Button { showsFit = true } label: {
                    ScoreRing(text: main.points, fraction: main.fraction, color: main.verdict.color(theme.colors))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(main.system.name) \(main.scoreText)" as String)
            }
        }
    }

    private var details: String {
        if let person { return person.summary }
        if let creator { return app.feed.facts(for: creator)?.summary ?? "" }
        let age = Calendar.current.dateComponents([.year], from: app.horoscope.dateOfBirth, to: .now).year ?? 0
        return ["\(age)", app.me.city, app.me.job].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Numbers

    /// Everyone sees how many. Only their owner can open them to see who.
    private var numbers: some View {
        let c = theme.colors, inbox = app.inbox
        let all: [(value: Int?, label: String, kind: PeopleListView.Kind)]
        if let creator {
            let n = isLive ? person?.interests : InterestNumbers(received: 8, sent: 5, matches: 3)
            let bride = creator.role == .bride
            all = [(n?.received, bride ? tr("Interested in her") : tr("Interested in him"), .interestedInMe),
                   (n?.sent, bride ? tr("Her interests") : tr("His interests"), .myInterests),
                   (n?.matches, tr("Matches"), .matches)]
        } else {
            all = [(inbox.pendingInterests.count, PeopleListView.Kind.interestedInMe.title, .interestedInMe),
                   (inbox.sentPending.count, PeopleListView.Kind.myInterests.title, .myInterests),
                   (isLive ? inbox.matches.count : inbox.acceptedInterests.count, PeopleListView.Kind.matches.title, .matches)]
        }
        return HStack(alignment: .top, spacing: 4) {
            ForEach(all, id: \.kind) { item in
                Button { onPeople?(item.kind) } label: {
                    VStack(spacing: 1) {
                        Text(item.value.map(Format.compact) ?? "–").textStyle(theme.type.stat).monospacedDigit().foregroundStyle(c.fg)
                        // Not before the profile is here: only it says "her" or "him".
                        Text(isLive && !isMe && person == nil ? " " : item.label).textStyle(theme.type.footnote).foregroundStyle(c.mut)
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(isMe)
                .accessibilityElement(children: .combine)
                .accessibilityRemoveTraits(isMe ? [] : .isButton)
            }
        }
    }

    // MARK: Biodata

    @ViewBuilder
    private var biodata: some View {
        VStack(spacing: 0) {
            if let person {
                ForEach(person.facts, id: \.name) { fact in
                    row(Self.symbols[fact.name] ?? "info.circle.fill", .brand, tr(word: fact.name), tr(word: fact.value))
                }
                if person.facts.isEmpty { empty("person.text.rectangle", tr("Nothing here yet.")) }
            } else if let creator {
                if isLive {
                    if let problem {
                        empty("wifi.exclamationmark", problem)
                        Button("Try again") { Task { await load() } }.buttonStyle(.ld(.tonal, size: .compact, fullWidth: false))
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 48)
                    }
                } else if let f = app.feed.facts(for: creator) {
                    row("person.3.fill", .brand, "Community", f.community)
                    row("star.fill", .gold, "Star · Rasi", "\(f.star) · \(f.rasi)")
                    row("number", .verified, "Life path", "\(f.lifePath)")
                }
            } else {
                let status = app.verification.status, me = app.me
                Button { app.openMyChart() } label: {
                    row("moon.stars.fill", .gold, tr("My horoscope"),
                        app.isNonBeliever ? tr("Non-believer") : app.hasChart ? tr(word: app.myChart.star) : tr("Add"), chevron: true)
                }
                .buttonStyle(.plain)
                Button { onVerify?() } label: {
                    row(status == .verified ? Icon.verified.rawValue : "person.text.rectangle.fill",
                        status == .verified ? .verified : .warning, tr("Verification"), status.label, chevron: true)
                }
                .buttonStyle(.plain)
                row(Self.symbols["Community"]!, .brand, tr("Community"), me.community.isEmpty ? tr("Not set") : tr(word: me.community))
                row(Self.symbols["Mother tongue"]!, .brand, tr("Mother tongue"), me.tongue.map { tr(word: $0.rawValue) } ?? tr("Not set"))
                row(Self.symbols["Education"]!, .brand, tr("Education"), me.education.isEmpty ? tr("Not set") : tr(word: me.education))
                row(Self.symbols["Height"]!, .brand, tr("Height"), me.height.isEmpty ? tr("Not set") : me.height)
            }
        }
        .padding(.horizontal, 16).padding(.top, 4)
    }

    private func row(_ symbol: String, _ tone: Tone, _ label: String, _ value: String, chevron: Bool = false) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(c.tone(tone)).frame(width: 28)
            Text(label).textStyle(theme.type.body).foregroundStyle(c.fg).rowText()
            Spacer(minLength: 8)
            Text(value).textStyle(theme.type.body).foregroundStyle(c.mut).rowText().multilineTextAlignment(.trailing)
            if chevron {
                Image(.chevronRight).font(.system(size: 13, weight: .semibold)).foregroundStyle(c.mut.opacity(0.6))
            }
        }
        .frame(minHeight: 50)
        .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 0.5) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private static let symbols = ["Community": "person.3.fill", "Mother tongue": "character.bubble.fill",
                                  "Education": "graduationcap.fill", "Height": "ruler.fill"]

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

    /// Real accounts have photo posts only, and nobody sees what others like or save.
    private var tabs: [Tab] {
        if !isLive { [.biodata, .videos, .photos, .liked] } else if isMe { [.biodata, .photos, .liked, .saved] } else { [.biodata, .photos] }
    }

    private var tabBar: some View {
        let c = theme.colors
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.self) { key in
                let on = tab == key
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
        case .saved, .biodata: EmptyView() // saved: real accounts only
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
                            InterestListView(kind: kind) { path.append(.profile($0)) }
                        } else {
                            PeopleListView(kind: kind)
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
