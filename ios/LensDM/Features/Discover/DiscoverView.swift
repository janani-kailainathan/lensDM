import SwiftUI

/// Search, trending hashtags and sounds, and a grid of popular posts.
struct DiscoverView: View {
    let topInset: CGFloat
    let open: (Post) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var tags: [String] = []
    @State private var sounds: [(sound: Sound, uses: String)] = []
    @State private var age: AgeRange = .any
    @State private var city = Self.any
    @State private var community = Self.any

    private static let any = "Any"

    enum AgeRange: String, CaseIterable, Identifiable {
        case any = "Any", early = "18–24", mid = "25–29", late = "30–34", over = "35+"
        var id: String { rawValue }
        func contains(_ n: Int) -> Bool {
            switch self {
            case .any: true
            case .early: (18...24).contains(n)
            case .mid: (25...29).contains(n)
            case .late: (30...34).contains(n)
            case .over: n >= 35
            }
        }
    }

    private var filtering: Bool { age != .any || city != Self.any || community != Self.any }

    var body: some View {
        let c = theme.colors
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let results = filtered(q)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 10) {
                    Image(.search).font(.system(size: 18)).foregroundStyle(c.mut)
                    TextField("Search videos, creators, sounds", text: $query)
                        .textStyle(theme.type.body)
                        .foregroundStyle(c.fg)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(.cancel).font(.system(size: 17)).foregroundStyle(c.mut)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.pop))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))

                filterBar

                FlowLayout(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        Chip(label: tag, isOn: q == tag, height: 36) { query = q == tag ? "" : tag }
                    }
                }

                if q.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Trending sounds").textStyle(theme.type.h2).foregroundStyle(c.fg)
                        ForEach(sounds, id: \.sound.id) { item in
                            HStack(spacing: 12) {
                                Image(.musicNote)
                                    .font(.system(size: 20))
                                    .foregroundStyle(theme.media.fg)
                                    .frame(width: 52, height: 52)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: item.sound.tint.a)))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.sound.title).textStyle(theme.type.bodyMedium).foregroundStyle(c.fg)
                                    Text("\(item.sound.artist) · \(item.uses)").textStyle(theme.type.label).foregroundStyle(c.mut)
                                }
                                Spacer()
                                Button("Use") { app.startCreate(.normal, source: nil) }
                                    .buttonStyle(.ld(.secondary, size: .compact, fullWidth: false))
                                    .fixedSize()
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(filtering ? "Matches for you" : (q.isEmpty ? "Popular this week" : "Results"))
                        .textStyle(theme.type.h2).foregroundStyle(c.fg)
                    if filtering && results.isEmpty {
                        EmptyState(icon: .search, title: "No matches",
                                   message: "Nobody fits all of these filters yet. Try a wider age range or another city.",
                                   action: ("Clear filters", { age = .any; city = Self.any; community = Self.any }))
                    } else if !q.isEmpty && results.isEmpty {
                        Text("No videos match “\(query)”. Try a creator name or a hashtag.")
                            .textStyle(theme.type.body).foregroundStyle(c.mut)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                        ForEach(Array(results.enumerated()), id: \.offset) { i, post in
                            Button { open(post) } label: {
                                Stripes(a: Color(hex: i % 2 == 1 ? post.creator.tint.a : post.creator.tint.b),
                                        b: theme.media.base, width: CGFloat(10 + (i % 3) * 4))
                                    .aspectRatio(3 / 4, contentMode: .fill)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(alignment: .bottomLeading) {
                                        HStack(spacing: 2) {
                                            Image(.play).font(.system(size: 11))
                                            Text(Format.compact(post.likeCount * (4 + i % 3))).textStyle(theme.type.caption).monospacedDigit()
                                        }
                                        .foregroundStyle(.white)
                                        .padding(6)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(post.caption), by \(post.creator.name)")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, topInset)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            tags = (try? await app.services.feed.trendingTags()) ?? []
            sounds = (try? await app.services.feed.trendingSounds()) ?? []
        }
    }

    /// Age, city and community filters for finding matches.
    private var filterBar: some View {
        let cities = Set(app.feed.facts.values.map(\.city)).sorted()
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                FilterMenu(title: "Age", value: age.rawValue, isOn: age != .any,
                           options: AgeRange.allCases.map(\.rawValue)) { age = AgeRange(rawValue: $0) ?? .any }
                FilterMenu(title: "City", value: city, isOn: city != Self.any,
                           options: [Self.any] + cities) { city = $0 }
                FilterMenu(title: "Community", value: community, isOn: community != Self.any,
                           options: [Self.any] + MyProfile.communities) { community = $0 }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func filtered(_ q: String) -> [Post] {
        let feed = app.feed
        if filtering {
            return feed.posts.filter { post in
                guard app.fitsPreference(post.creator), let f = feed.facts(for: post.creator) else { return false }
                return age.contains(f.age)
                    && (city == Self.any || f.city == city)
                    && (community == Self.any || f.community == community)
            }
        }
        let posts = feed.posts
        guard !q.isEmpty else { return posts + posts.prefix(4) }
        let needle = q.hasPrefix("#") ? String(q.dropFirst()) : q
        return posts.filter {
            "\($0.caption) \($0.creator.handle) \($0.tags) \($0.creator.name)".lowercased().contains(needle)
        }
    }
}

/// Lays out children left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for row in rows {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !row.items.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// A filter chip that opens a menu of options.
private struct FilterMenu: View {
    let title: String
    let value: String
    let isOn: Bool
    let options: [String]
    let select: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    Haptics.tap()
                    select(option)
                } label: {
                    if option == value { Label(option, systemImage: Icon.check.rawValue) } else { Text(option) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(isOn ? "\(title): \(value)" : title)
                Image(.expandMore).font(.system(size: 11, weight: .semibold))
            }
            .textStyle(theme.type.label)
            .foregroundStyle(isOn ? c.pfg : c.fg)
            .padding(.horizontal, 13)
            .frame(height: 36)
            .background(Capsule().fill(isOn ? c.pri : c.card))
            .overlay(Capsule().strokeBorder(isOn ? c.pri : c.bd, lineWidth: 1))
        }
        .accessibilityLabel("\(title) filter, \(value)")
    }
}
