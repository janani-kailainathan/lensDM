import SwiftUI

/// Home › Discover: search, trending tags, matches for you (with filters)
/// and popular videos.
struct DiscoverView: View {
    let open: (Post) -> Void
    var openProfile: ((Creator) -> Void)? = nil

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var tags: [String] = []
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

    var body: some View {
        let c = theme.colors
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let results = posts(matching: q)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            Chip(label: tag, isOn: q == tag) { query = q == tag ? "" : tag }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
                .padding(.top, 2)
                .padding(.bottom, 22)

                if q.isEmpty { matchesForYou.padding(.bottom, 26) }

                Text(q.isEmpty ? "Popular this week" : "Results")
                    .textStyle(theme.type.h2).foregroundStyle(c.fg)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                if !q.isEmpty && results.isEmpty {
                    Text("No videos for “\(query)”. Try one of the tags above.")
                        .textStyle(theme.type.body).foregroundStyle(c.mut)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 32).padding(.vertical, 24)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                    ForEach(Array(results.enumerated()), id: \.offset) { i, post in
                        Button { open(post) } label: { tile(post, index: i) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Play video by \(post.creator.handle)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 40)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "People, videos, #tags")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .scrollDismissesKeyboard(.interactively)
        .background(c.bg.ignoresSafeArea())
        .task { tags = (try? await app.services.feed.trendingTags()) ?? [] }
    }

    // MARK: Matches for you

    /// People who fit the user's preference and the filters, best match first.
    private var people: [(creator: Creator, report: MatchReport)] {
        app.horoscopeMatches.filter { item in
            let f = item.report.facts
            return age.contains(f.age)
                && (city == Self.any || f.city == city)
                && (community == Self.any || f.community == community)
        }
    }

    private var matchesForYou: some View {
        let c = theme.colors
        let people = self.people
        let cities = Set(app.feed.facts.values.map(\.city)).sorted()
        let communities = Set(app.feed.facts.values.map(\.community)).sorted()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Matches for you").textStyle(theme.type.h2).foregroundStyle(c.fg)
                Spacer()
                Text("\(people.count) \(people.count == 1 ? "person" : "people")")
                    .textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    FilterMenu(title: "Any age", value: age == .any ? "Any age" : age.rawValue,
                               options: AgeRange.allCases.map(\.rawValue)) { age = AgeRange(rawValue: $0) ?? .any }
                    FilterMenu(title: "Any city", value: city == Self.any ? "Any city" : city,
                               options: [Self.any] + cities) { city = $0 }
                    FilterMenu(title: "Any community", value: community == Self.any ? "Any community" : community,
                               options: [Self.any] + communities) { community = $0 }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.bottom, 12)

            if people.isEmpty {
                HStack {
                    Text("No one fits these filters.").textStyle(theme.type.label).foregroundStyle(c.mut)
                    Spacer()
                    Button("Reset") { age = .any; city = Self.any; community = Self.any }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(c.pri)
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.card))
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(people, id: \.creator.handle) { item in
                            Button { openProfile?(item.creator) } label: { personCard(item.creator, item.report) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(item.creator.name), \(item.report.percent) percent match")
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func personCard(_ creator: Creator, _ r: MatchReport) -> some View {
        let c = theme.colors
        let strong = r.percent >= 75
        return VStack(spacing: 8) {
            Avatar(initial: creator.initial, tint: Color(hex: creator.tint.a), size: 72)
                .overlay(alignment: .bottomTrailing) {
                    if creator.isVerified {
                        Image(.verified).font(.system(size: 18)).foregroundStyle(c.pri)
                            .background(Circle().fill(c.card).padding(1))
                            .accessibilityLabel("Verified")
                    }
                }
            VStack(spacing: 1) {
                Text(creator.firstName).font(.system(size: 15, weight: .semibold)).foregroundStyle(c.fg).lineLimit(1)
                Text("\(r.facts.age) · \(r.facts.city)").textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1)
            }
            Text("\(r.percent)% match")
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(strong ? c.ok : c.fg)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(strong ? c.okbg : c.fill))
        }
        .padding(.top, 16).padding(.horizontal, 12).padding(.bottom, 12)
        .frame(width: 140)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.card))
    }

    // MARK: Grid

    private func tile(_ post: Post, index i: Int) -> some View {
        Stripes(a: Color(hex: i % 2 == 1 ? post.creator.tint.a : post.creator.tint.b),
                b: theme.media.base, width: CGFloat(12 + (i % 3) * 4))
            .aspectRatio(3 / 4, contentMode: .fill)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 2) {
                    Image(.play).font(.system(size: 11))
                    Text(Format.compact(post.likeCount * (4 + i % 3))).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Capsule().fill(.black.opacity(0.45)))
                .padding(8)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 6) {
                    Avatar(initial: post.creator.initial, tint: Color(hex: post.creator.tint.a), size: 22)
                    Text("@\(post.creator.handle)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            }
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func posts(matching q: String) -> [Post] {
        let posts = app.feed.posts
        guard !q.isEmpty else { return posts }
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
/// A filter pill that opens a menu of options.
private struct FilterMenu: View {
    let title: String
    let value: String
    let options: [String]
    let select: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let isOn = value != title
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    Haptics.tap()
                    select(option)
                } label: {
                    let shown = option == "Any" ? title : option
                    if shown == value { Label(shown, systemImage: Icon.check.rawValue) } else { Text(shown) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(value)
                Image(.expandMore).font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 15, weight: isOn ? .semibold : .medium))
            .foregroundStyle(isOn ? c.onPriContainer : c.fg)
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(height: 34)
            .background(Capsule().fill(isOn ? c.priContainer : c.fill))
        }
        .accessibilityLabel("\(title) filter, \(value)")
    }
}
