import SwiftUI

/// A creator's profile, or the user's own (Me tab): a short cover, the
/// person centred under it, an info card, and their posts.
struct ProfileView: View {
    enum Subject { case creator(Creator), me }

    private enum Tab: String, CaseIterable {
        case videos, photos, liked
        var symbol: String {
            switch self {
            case .videos: "play.rectangle"
            case .photos: "photo.on.rectangle"
            case .liked: "heart"
            }
        }
        var label: String {
            switch self {
            case .videos: "Videos"
            case .photos: "Photos"
            case .liked: "Likes"
            }
        }
    }

    let subject: Subject
    var onClose: (() -> Void)?
    var onMatch: ((Creator) -> Void)?
    var onSettings: (() -> Void)?
    var onEdit: (() -> Void)?
    var onVerify: (() -> Void)?
    /// Opens the list behind a stat (followers, interests…).
    var onPeople: ((PeopleListView.Kind) -> Void)?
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
    private var creator: Creator? { if case let .creator(c) = subject { c } else { nil } }

    var body: some View {
        let c = theme.colors
        GeometryReader { geo in
            ZStack(alignment: .top) {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        // 150pt under a 47pt status bar in the design.
                        cover(height: geo.safeAreaInsets.top + 103)
                        header
                            .padding(.horizontal, 16)
                            .padding(.top, -58)
                            .padding(.bottom, 16)
                        infoCard
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                        Section {
                            tabContent
                        } header: {
                            tabBar.padding(.top, scrolled ? geo.safeAreaInsets.top + 50 : 0)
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

                topBar
            }
            .background(c.bg.ignoresSafeArea())
        }
        .shadow(color: .black.opacity(isMe ? 0 : 0.35), radius: 15, x: -12)
        .onAppear {
            if let initialTab, let t = Tab(rawValue: initialTab) { tab = t }
        }
        // White status bar text over the dark cover; normal once scrolled.
        .onChange(of: !scrolled && isTopmost, initial: true) { _, under in app.setCover(coverID, underStatusBar: under) }
        .onDisappear { app.setCover(coverID, underStatusBar: false) }
    }

    // MARK: Top bar

    private var topBar: some View {
        let c = theme.colors
        let name = creator?.name ?? app.me.name
        return HStack(spacing: 8) {
            if let onClose {
                GlassCircleButton(icon: .back, label: "Back", size: 44, iconSize: 18, action: onClose)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
            Text(name)
                .textStyle(theme.type.h3)
                .foregroundStyle(c.fg)
                .frame(maxWidth: .infinity)
                .opacity(scrolled ? 1 : 0)
            GlassCircleButton(icon: isMe ? .settings : .moreHoriz, label: isMe ? "Settings" : "More options",
                              size: 44, iconSize: 19) {
                if isMe { onSettings?() } else if let creator { app.showToast("Block, report or share @\(creator.handle)") }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background {
            Rectangle().fill(.bar)
                .opacity(scrolled ? 1 : 0)
                .ignoresSafeArea(edges: .top)
        }
    }

    // MARK: Header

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
            Avatar(initial: creator?.initial ?? app.me.initial, tint: Color(hex: tint.a), size: 92)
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
                if !details.isEmpty {
                    Text(details).textStyle(theme.type.label).monospacedDigit().foregroundStyle(c.mut)
                }
            }

            HStack(spacing: 0) {
                ForEach(stats, id: \.label) { stat in
                    Button { if let kind = stat.kind { onPeople?(kind) } } label: {
                        VStack(spacing: 1) {
                            Text(stat.value).textStyle(theme.type.stat).monospacedDigit().foregroundStyle(c.fg)
                            Text(stat.label).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1)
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
                Button {
                    let handle = creator?.handle ?? app.me.handle
                    UIPasteboard.general.string = "https://lensdm.com/@\(handle)"
                    app.showToast("Copied lensdm.com/@\(handle)")
                } label: {
                    Image(.iosShare).font(.system(size: 17, weight: .medium)).foregroundStyle(c.fg)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.fill))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share profile")
            }
            .padding(.top, 2)
        }
    }

    private var details: String {
        if let creator {
            guard let f = app.feed.facts(for: creator) else { return "" }
            return f.summary
        }
        let age = Calendar.current.dateComponents([.year], from: app.horoscope.dateOfBirth, to: .now).year ?? 0
        return "\(age) · \(app.me.city) · \(app.me.job)"
    }

    private var stats: [(value: String, label: String, kind: PeopleListView.Kind?)] {
        if creator != nil {
            return [("12", "Posts", nil),
                    (Format.compact(creator?.followers ?? 0), "Followers", .followers),
                    (Format.compact(creator?.following ?? 0), "Following", .following)]
        }
        let inbox = app.inbox
        let interestedInMe = inbox.interests.filter { $0.direction == .received && $0.status != .declined }.count
        let mine = inbox.interests.filter { $0.direction == .sent && $0.status != .declined }.count
        return [("\(app.myPostCount)", "Posts", nil), ("\(interestedInMe)", "Interested in me", .interestedInMe),
                ("\(mine)", "My interests", .myInterests)]
    }

    /// Edit profile for the user; Send interest (and its later states) for
    /// someone who fits their preference; Follow for everyone else.
    @ViewBuilder
    private var mainAction: some View {
        let c = theme.colors
        if let creator {
            if app.fitsPreference(creator) {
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
        if let creator {
            if let f = app.feed.facts(for: creator) {
                GroupedSection(separatorInset: 58) {
                    if app.fitsPreference(creator), let r = app.feed.report(for: creator) {
                        Button { onMatch?(creator) } label: {
                            infoRow(glyph: AnyView(VennGlyph(lineWidth: 1.8).foregroundStyle(.white).frame(width: 18, height: 12)),
                                    tint: c.pri, label: r.label,
                                    sub: "Porondam \(r.porondamTotal)/20 · Thirukanitham \(r.poruthamTotal)/10",
                                    value: "\(r.percent)%", valueColor: r.percent >= 75 ? c.ok : c.fg, chevron: true)
                        }
                        .buttonStyle(.plain)
                    }
                    infoRow(symbol: "person.3.fill", tint: Color(hex: 0xFF2D55), label: "Community", value: f.community)
                    infoRow(symbol: "star.fill", tint: Color(hex: 0xFF9500), label: "Star · Rasi", value: "\(f.star) · \(f.rasi)")
                    infoRow(symbol: "number", tint: Color(hex: 0x007AFF), label: "Life path", value: "\(f.lifePath)")
                }
            }
        } else {
            let names = HoroscopeSystem.allCases.filter(app.horoscope.systems.contains).map(\.name)
            GroupedSection(separatorInset: 58) {
                Button { app.tab = .horoscope } label: {
                    infoRow(symbol: "cloud.moon.fill", tint: Color(hex: 0x5E5CE6), label: "My horoscope",
                            sub: names.joined(separator: " · "), value: app.myChart.star, chevron: true)
                }
                .buttonStyle(.plain)
                Button { onVerify?() } label: {
                    let status = app.verification.status
                    infoRow(symbol: status == .verified ? Icon.verified.rawValue : "person.text.rectangle.fill",
                            tint: status == .verified ? Color(hex: 0x34C759) : Color(hex: 0xFF9500),
                            label: "Verification",
                            value: status == .verified ? "Verified" : status == .pending ? "In review" : "Not verified",
                            chevron: true)
                }
                .buttonStyle(.plain)
                infoRow(symbol: "person.3.fill", tint: Color(hex: 0xFF2D55), label: "Community", value: app.me.community)
            }
        }
    }

    private func infoRow(symbol: String? = nil, glyph: AnyView? = nil, tint: Color, label: String, sub: String? = nil,
                         value: String, valueColor: Color? = nil, chevron: Bool = false) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            if let glyph {
                glyph.frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint))
            } else if let symbol {
                SettingsIcon(systemName: symbol, tint: tint)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label).textStyle(theme.type.body).foregroundStyle(c.fg).lineLimit(1)
                if let sub, !sub.isEmpty {
                    Text(sub).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(value)
                .textStyle(theme.type.body)
                .fontWeight(valueColor == nil ? .regular : .semibold)
                .foregroundStyle(valueColor ?? c.mut)
                .lineLimit(1)
            if chevron {
                Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(c.mut.opacity(0.6))
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Tabs

    private var tabBar: some View {
        let c = theme.colors
        return HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { key in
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
                empty("video", "Your videos will appear here.")
            } else {
                grid(count: count, offset: 0, icon: .play, newFirst: isMe && app.lastPostIsNew)
            }
        case .photos:
            grid(count: isMe ? 3 : 6, offset: 2, icon: .favorite, newFirst: false)
        case .liked:
            if isMe {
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
    enum Route: Hashable { case edit, settings, people(PeopleListView.Kind) }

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
                        isTopmost: path.isEmpty)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .edit: EditProfileView(onVerify: { showVerify = true })
                    case .settings: SettingsView(onEdit: { path.append(.edit) }, onVerify: { showVerify = true })
                    case let .people(kind): PeopleListView(owner: nil, kind: kind)
                    }
                }
        }
        .sheet(isPresented: $showVerify) {
            NavigationStack {
                IDCheckStep(inSheet: true) { showVerify = false }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { showVerify = false } }
                    }
            }
            .themed(themeStore.theme)
            .toastHost()
        }
        .sheet(isPresented: $showType) {
            TypeSpecimenView().themed(themeStore.theme)
        }
        .onAppear {
            if app.pendingMeTab == "details" { path = [.edit] }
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
