import SwiftUI

/// A creator's profile, or the user's own (Me tab).
struct ProfileView: View {
    enum Subject { case creator(Creator), me }

    private enum Tab: String {
        case videos, remixes, liked, details, horoscope
    }

    let subject: Subject
    var onClose: (() -> Void)?
    var onMatch: ((Creator) -> Void)?
    var onSettings: (() -> Void)?
    var initialTab: String?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var tab: Tab = .videos
    @State private var scrolled = false

    private var isMe: Bool { if case .me = subject { true } else { false } }
    private var creator: Creator? { if case let .creator(c) = subject { c } else { nil } }

    var body: some View {
        let c = theme.colors
        GeometryReader { geo in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    cover(top: geo.safeAreaInsets.top + 50)
                    header
                        .padding(.horizontal, 20)
                        .padding(.top, -46)
                        .padding(.bottom, 22)
                    Section {
                        tabContent
                    } header: {
                        tabBar
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 150 } action: { _, new in
                withAnimation(.easeOut(duration: 0.2)) { scrolled = new }
            }
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
            .background(c.bg.ignoresSafeArea())
        }
        .shadow(color: .black.opacity(isMe ? 0 : 0.35), radius: 15, x: -12)
        .onAppear {
            if let initialTab, let t = Tab(rawValue: initialTab) { tab = t }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        let c = theme.colors
        let name = creator?.name ?? app.me.name
        return HStack(spacing: 8) {
            if let onClose {
                IconButton(icon: .back, label: "Back", size: 38, iconSize: 17, foreground: theme.media.fg, blur: true, action: onClose)
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
            Text(name)
                .textStyle(theme.type.h3)
                .foregroundStyle(c.fg)
                .frame(maxWidth: .infinity)
                .opacity(scrolled ? 1 : 0)
            IconButton(icon: isMe ? .menu : .moreHoriz, label: isMe ? "Settings" : "More", size: 38, iconSize: 17,
                       foreground: theme.media.fg, blur: true) {
                if isMe { onSettings?() } else if let creator { app.showToast("Block, report or share @\(creator.handle)") }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 50)
        .background {
            c.bg.opacity(scrolled ? 1 : 0)
                .ignoresSafeArea(edges: .top)
                .overlay(alignment: .bottom) { Rectangle().fill(c.bd.opacity(scrolled ? 1 : 0)).frame(height: 1) }
        }
    }

    // MARK: Header

    private var tint: PlaceholderTint { creator?.tint ?? app.me.tint }

    /// Cover photo, drawn from the very top of the screen behind the top bar.
    private func cover(top: CGFloat) -> some View {
        Stripes(a: Color(hex: tint.a), b: Color(hex: tint.b), width: 14)
            .frame(height: 184)
            .overlay { PlaceholderLabel(text: "cover photo") }
            .overlay(alignment: .top) {
                // In light mode the status bar text is dark: soften the top
                // of the cover so it stays readable over any photo.
                if theme.scheme == .light {
                    LinearGradient(colors: [theme.colors.bg.opacity(0.85), theme.colors.bg.opacity(0)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: top)
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [theme.colors.bg.opacity(0), theme.colors.bg], startPoint: .top, endPoint: .bottom)
                    .frame(height: 72)
            }
            .padding(.top, -top)
    }

    private var header: some View {
        let c = theme.colors
        let featured = creator?.isFeatured ?? false
        let verified = creator?.isVerified ?? (app.verification.status == .verified)
        return VStack(alignment: .leading, spacing: 14) {
            Avatar(initial: creator?.initial ?? app.me.initial, tint: Color(hex: tint.a), size: 92)
                .padding(4).background(Circle().fill(c.bg))
                .overlay { if featured { Circle().strokeBorder(c.gold, lineWidth: 2).padding(2) } }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(creator?.name ?? app.me.name).textStyle(theme.type.name).foregroundStyle(c.fg)
                    if verified { Image(.verified).font(.system(size: 19)).foregroundStyle(c.ok).accessibilityLabel("Verified") }
                }
                if !details.isEmpty {
                    Text(details).textStyle(theme.type.body).foregroundStyle(c.fg)
                }
                FlowLayout(spacing: 8) {
                    Text("@\(creator?.handle ?? app.me.handle)")
                    if featured {
                        Text("·")
                        HStack(spacing: 4) {
                            Image(.star).font(.system(size: 13)).foregroundStyle(c.gold)
                            Text("Featured creator")
                        }
                    }
                }
                .textStyle(theme.type.label)
                .foregroundStyle(c.mut)
            }

            Text(creator?.bio ?? app.me.bio).textStyle(theme.type.bodyLarge).foregroundStyle(c.fg)

            actions

            if let creator, let report = app.feed.report(for: creator) {
                Button { onMatch?(creator) } label: {
                    card(title: report.label,
                         subtitle: "Porondam \(report.porondamTotal)/20 · Porutham \(report.poruthamTotal)/10 · Numbers \(report.myLifePath) & \(report.theirLifePath)",
                         trailing: .chevronRight) {
                        MatchRing(fraction: Double(report.percent) / 100, size: 58, thickness: 5, hole: c.card) {
                            Text("\(report.percent)%").textStyle(theme.type.labelStrong).monospacedDigit().foregroundStyle(c.fg)
                                .dynamicTypeSize(...DynamicTypeSize.large)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            if isMe {
                Button { tab = .horoscope } label: {
                    card(title: "My horoscope",
                         subtitle: "\(app.myChart.star) · \(app.myChart.rasi) · Life path \(app.myChart.lifePath)",
                         trailing: .edit) {
                        Image(.horoscope)
                            .font(.system(size: 22))
                            .foregroundStyle(c.gold)
                            .frame(width: 48, height: 48)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.pop))
                    }
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 22) {
                stat(creator?.following ?? app.me.following, "Following")
                stat(creator?.followers ?? app.me.followers, "Followers")
                stat(creator?.totalLikes ?? app.me.totalLikes, "Likes")
            }
        }
    }

    // MARK: Actions

    /// The row of buttons under the bio. For someone who fits the user's
    /// preference, the interest is the main action and Follow is secondary.
    @ViewBuilder
    private var actions: some View {
        let c = theme.colors
        if let creator {
            let following = app.isFollowing(creator)
            HStack(spacing: 8) {
                if app.fitsPreference(creator) {
                    interestButton(creator)
                    Button { app.toggleFollow(creator) } label: {
                        Text(following ? "Following" : "Follow")
                    }
                    .buttonStyle(.ld(.secondary, size: .compact, shape: .capsule, fullWidth: false))
                } else {
                    Button { app.toggleFollow(creator) } label: {
                        HStack(spacing: 6) {
                            Image(following ? .check : .personAdd).font(.system(size: 15))
                            Text(following ? "Following" : "Follow")
                        }
                    }
                    .buttonStyle(.ld(following ? .secondary : .primary, size: .compact, shape: .capsule))
                    IconButton(icon: .mail, label: "Message", size: 40, iconSize: 17, background: c.card, border: c.bd) {
                        app.showToast("Opening chat with \(creator.firstName)")
                    }
                }
            }
        } else {
            HStack(spacing: 8) {
                Button { tab = .details } label: {
                    HStack(spacing: 6) {
                        Image(.edit).font(.system(size: 15))
                        Text("Edit profile")
                    }
                }
                .buttonStyle(.ld(.secondary, size: .compact, shape: .capsule))
                Button {
                    UIPasteboard.general.string = "https://lensdm.com/@\(app.me.handle)"
                    app.showToast("Copied lensdm.com/@\(app.me.handle)")
                } label: {
                    HStack(spacing: 6) {
                        Image(.iosShare).font(.system(size: 15))
                        Text("Share profile")
                    }
                }
                .buttonStyle(.ld(.secondary, size: .compact, shape: .capsule))
            }
        }
    }

    /// Send interest → Interest sent; Accept for one received; Message once accepted.
    @ViewBuilder
    private func interestButton(_ creator: Creator) -> some View {
        let interest = app.inbox.interest(with: creator)
        switch (interest?.direction, interest?.status) {
        case (_, .accepted?):
            Button { app.openChat(with: creator) } label: {
                HStack(spacing: 6) { Image(.send).font(.system(size: 15)); Text("Message") }
            }
            .buttonStyle(.ld(.primary, size: .compact, shape: .capsule))
        case (.received?, .pending?):
            Button {
                if let interest { Task { _ = await app.accept(interest) } }
            } label: {
                HStack(spacing: 6) { Image(.favorite).font(.system(size: 15)); Text("Accept interest") }
            }
            .buttonStyle(.ld(.primary, size: .compact, shape: .capsule))
        case (.sent?, .pending?):
            Button { app.toggleInterest(creator) } label: {
                HStack(spacing: 6) { Image(.check).font(.system(size: 15)); Text("Interest sent") }
            }
            .buttonStyle(.ld(.secondary, size: .compact, shape: .capsule))
            .accessibilityHint("Tap to withdraw")
        default:
            Button { app.toggleInterest(creator) } label: {
                HStack(spacing: 6) { Image(.favorite).font(.system(size: 15)); Text("Send interest") }
            }
            .buttonStyle(.ld(.primary, size: .compact, shape: .capsule))
        }
    }

    private var details: String {
        if let creator {
            guard let f = app.feed.facts(for: creator) else { return "" }
            return "\(f.summary) · \(f.community)"
        }
        return "\(app.me.community) · \(app.me.city) · \(app.me.job)"
    }

    private func card<Leading: View>(title: String, subtitle: String, trailing: Icon, @ViewBuilder leading: () -> Leading) -> some View {
        let c = theme.colors
        return HStack(spacing: 14) {
            leading()
            VStack(alignment: .leading, spacing: 4) {
                Text(title).textStyle(theme.type.bodyStrong).foregroundStyle(c.fg)
                Text(subtitle).textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(trailing).font(.system(size: 16)).foregroundStyle(c.mut)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(Format.compact(value)).textStyle(theme.type.stat).monospacedDigit().foregroundStyle(theme.colors.fg)
            Text(label).textStyle(theme.type.label).foregroundStyle(theme.colors.mut)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Tabs

    private var tabs: [(Tab, Icon, String)] {
        isMe
            ? [(.videos, .gridView, "Videos"), (.details, .badge, "Profile"), (.horoscope, .horoscope, "Horoscope")]
            : [(.videos, .gridView, "Videos"), (.remixes, .remix, "Remixes"), (.liked, .favorite, "Liked")]
    }

    private var tabBar: some View {
        let c = theme.colors
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.0) { key, icon, label in
                let on = tab == key
                Button { tab = key } label: {
                    HStack(spacing: 6) {
                        Image(icon).font(.system(size: 15))
                        Text(label).textStyle(theme.type.label)
                    }
                    .foregroundStyle(on ? c.fg : c.mut)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .overlay(alignment: .bottom) { Rectangle().fill(on ? c.fg : .clear).frame(height: 2) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .background(c.bg)
        .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 1) }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .details: MyDetailsForm().padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 32)
        case .horoscope: MyHoroscopeForm().padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 32)
        case .videos:
            let count = isMe ? app.myPostCount : 12
            if count == 0 {
                empty(.lock, "Your videos will appear here.")
            } else {
                grid(count: count, offset: 0, newFirst: isMe && app.lastPostIsNew)
            }
        case .remixes:
            grid(count: 5, offset: 3, newFirst: false)
        case .liked:
            empty(.lock, "Only \(creator?.firstName ?? "you") can see videos they liked.")
        }
    }

    private func empty(_ icon: Icon, _ text: String) -> some View {
        VStack(spacing: 8) {
            Image(icon).font(.system(size: 30))
            Text(text).textStyle(theme.type.body).multilineTextAlignment(.center)
        }
        .foregroundStyle(theme.colors.mut)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40).padding(.vertical, 48)
    }

    private func grid(count: Int, offset: Int, newFirst: Bool) -> some View {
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
                            Image(.play).font(.system(size: 11))
                            Text(Format.compact(views)).textStyle(theme.type.caption).monospacedDigit()
                        }
                        .foregroundStyle(.white)
                        .padding(6)
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Video, \(Format.compact(views)) views")
            }
        }
        .padding(.top, 2)
    }
}

/// The Me tab: the user's own profile, with settings.
struct MeView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @State private var showSettings = false
    @State private var showType = false
    @State private var initialTab: String?

    var body: some View {
        ProfileView(subject: .me, onSettings: { showSettings = true }, initialTab: initialTab)
            .id(initialTab)
            .sheet(isPresented: $showSettings) {
                SettingsView().themed(themeStore.theme).toastHost()
            }
            .sheet(isPresented: $showType) {
                TypeSpecimenView().themed(themeStore.theme)
            }
            .onAppear {
                if let t = app.pendingMeTab {
                    app.pendingMeTab = nil
                    initialTab = t
                }
                switch app.debugJump {
                case .medetails: initialTab = "details"
                case .mehoroscope: initialTab = "horoscope"
                case .settings: showSettings = true
                case .type: showType = true
                default: break
                }
                if app.debugJump != nil { app.debugJump = nil }
            }
    }
}
