import SwiftUI

/// What Discover shows for a real account.
@Observable
final class DiscoverModel {
    struct Request: Equatable {
        var query = ""
        var filter = PeopleFilter()
        /// Someone was blocked, so the lists changed.
        var blocks = 0
    }

    private(set) var tags: [String] = []
    private(set) var cities: [String] = []
    /// Popular posts, or those a search found.
    private(set) var posts: [Post] = []
    private(set) var people: [FoundPerson] = []
    private(set) var fits: [String: Compatibility] = [:]
    /// What is on show. Nil until something is loaded.
    private(set) var shown: Request?
    private(set) var problem: String?

    private var nextPeople: String?
    private var nextPosts: String?
    private var loadingMore = false

    /// Keeps the old lists on show while it loads. Coming back to the page
    /// with the same request keeps them, and the place in them.
    func load(_ request: Request, app: AppModel, again: Bool = false) async {
        guard let social = app.services.social, again || shown != request || problem != nil else { return }
        problem = nil
        do {
            if request.query.isEmpty {
                async let start = social.discover()
                async let found = social.people(request.filter)
                let (new, list) = try await (start, found)
                (tags, cities) = (new.tags, new.cities)
                show(new.popular, list, app)
            } else {
                async let matching = social.posts(matching: request.query)
                async let found = social.people(PeopleFilter(query: request.query))
                let (page, list) = try await (matching, found)
                show(page, list, app)
            }
            try Task.checkCancellation()
            shown = request
        } catch is CancellationError { return // something else is asked for now
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
            return
        }
        await score(people, app)
    }

    private func show(_ page: LiveSocialService.Page, _ list: LiveSocialService.PeoplePage, _ app: AppModel) {
        guard !Task.isCancelled else { return }
        app.feed.learn(page)
        (posts, nextPosts) = (page.posts, page.next)
        (people, nextPeople) = (list.people, list.next)
    }

    func morePeople(_ app: AppModel) async {
        guard let request = shown, let cursor = nextPeople, let social = app.services.social, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let list = try? await social.people(request.filter, after: cursor), request == shown, cursor == nextPeople else { return }
        let known = Set(people.map(\.id)), new = list.people.filter { !known.contains($0.id) }
        people += new
        nextPeople = list.next
        await score(new, app)
    }

    func morePosts(_ app: AppModel) async {
        guard let request = shown, let cursor = nextPosts, let social = app.services.social, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await social.posts(matching: request.query, after: cursor), request == shown, cursor == nextPosts else { return }
        let known = Set(posts.map(\.id))
        app.feed.learn(page)
        posts += page.posts.filter { !known.contains($0.id) }
        nextPosts = page.next
    }

    /// The scores are extra: without them the people are still there.
    private func score(_ people: [FoundPerson], _ app: AppModel) async {
        guard app.hasChart, !people.isEmpty, let social = app.services.social,
              let new = try? await social.compatibility(with: people.map(\.id)) else { return }
        fits.merge(new) { $1 }
    }
}

/// Home › Discover of a real account: people who fit, tags and popular posts,
/// and a search for people and posts. `DiscoverView` is the one for sample data.
struct LiveDiscoverView: View {
    let openPost: (Post) -> Void
    let openProfile: (Creator) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var model = DiscoverModel()
    @State private var query = ""
    @State private var filter = PeopleFilter()

    private var request: DiscoverModel.Request {
        .init(query: query.trimmingCharacters(in: .whitespacesAndNewlines), filter: filter, blocks: app.blocks)
    }

    var body: some View {
        let request = self.request, searching = !request.query.isEmpty
        // Results of the search before the current one stay until it is done.
        let ready = model.shown.map { $0.query.isEmpty != searching } ?? false
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let problem = model.problem {
                    note(problem)
                    Button("Try again") { Task { await model.load(request, app: app) } }
                        .buttonStyle(.ld(.primary, fullWidth: false)).frame(maxWidth: .infinity)
                } else if !ready {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if searching {
                    results
                } else {
                    if !model.tags.isEmpty { tags }
                    peopleForYou
                    if !model.posts.isEmpty { section(tr("Popular this week")) { grid } }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "People, posts, #tags")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.load(self.request, app: app, again: true) }
        .background(theme.colors.bg.ignoresSafeArea())
        .task(id: request) {
            if model.shown != nil, model.shown?.query != request.query { // still typing
                try? await Task.sleep(for: .milliseconds(350))
                if Task.isCancelled { return }
            }
            await model.load(request, app: app)
        }
    }

    // MARK: Before a search

    private var tags: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.tags, id: \.self) { tag in Chip(label: "#" + tag, isOn: false) { query = "#" + tag } }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }

    private var peopleForYou: some View {
        section(tr("People for you")) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    menu(tr("Age"), PeopleFilter.Ages.allCases, $filter.ages) { $0.label }
                    menu(tr("City"), model.cities, $filter.city) { $0 }
                    menu(tr("Community"), MyProfile.communities, $filter.community) { tr(word: $0) }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            if model.people.isEmpty {
                VStack(spacing: 12) {
                    note(filter == PeopleFilter() ? tr("No one fits your match preferences yet. You can change them in Settings.") : tr("No one fits these filters."))
                    if filter != PeopleFilter() {
                        Button("Reset filters") { filter = PeopleFilter() }.buttonStyle(.ld(.tonal, size: .compact, fullWidth: false))
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(model.people) { found in
                            Button { openProfile(found.person) } label: { card(found) }
                                .buttonStyle(.plain)
                                .task { if found.id == model.people.last?.id { await model.morePeople(app) } }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func menu<Value: Hashable>(_ title: String, _ options: [Value], _ choice: Binding<Value?>, label: @escaping (Value) -> String) -> some View {
        let c = theme.colors, isOn = choice.wrappedValue != nil
        return Menu {
            Picker(title, selection: choice) {
                Text("Any").tag(Value?.none)
                ForEach(options, id: \.self) { Text(label($0)).tag(Optional($0)) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(choice.wrappedValue.map(label) ?? title)
                Image(.expandMore).font(.system(size: 12, weight: .semibold))
            }
            .font(.system(size: 15, weight: isOn ? .semibold : .medium))
            .foregroundStyle(isOn ? c.onPriContainer : c.fg)
            .padding(.leading, 14).padding(.trailing, 10)
            .frame(height: 34)
            .background(Capsule().fill(isOn ? c.priContainer : c.fill))
        }
        .accessibilityLabel(title)
        .accessibilityValue(choice.wrappedValue.map(label) ?? tr("Any"))
    }

    private func card(_ found: FoundPerson) -> some View {
        let c = theme.colors, person = found.person
        return VStack(spacing: 8) {
            Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 72, photo: person.photo)
                .overlay(alignment: .bottomTrailing) {
                    if person.isVerified {
                        Image(.verified).font(.system(size: 18)).foregroundStyle(c.pri)
                            .background(Circle().fill(c.card).padding(1))
                            .accessibilityLabel("Verified")
                    }
                }
            VStack(spacing: 1) {
                Text(person.firstName).font(.system(size: 15, weight: .semibold)).foregroundStyle(c.fg).lineLimit(1)
                Text(found.place).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1)
            }
            // Keeps the height of the cards equal.
            score(found) ?? score(text: " ", good: false).hidden().eraseToAnyView()
        }
        .padding(.top, 16).padding(.horizontal, 12).padding(.bottom, 12)
        .frame(width: 140)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.card))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if model.people.isEmpty && model.posts.isEmpty {
            note(tr("Nothing found. Try a first name, a username or a #tag."))
        }
        if !model.people.isEmpty {
            section(tr("People")) {
                LazyVStack(spacing: 0) {
                    ForEach(model.people) { found in
                        Button { openProfile(found.person) } label: { row(found) }.buttonStyle(.plain)
                    }
                }
            }
        }
        if !model.posts.isEmpty { section(tr("Posts")) { grid } }
    }

    private func row(_ found: FoundPerson) -> some View {
        let c = theme.colors, person = found.person
        return HStack(spacing: 12) {
            Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 48, photo: person.photo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                    if person.isVerified {
                        Image(.verified).font(.system(size: 14)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                    }
                }
                Text("@\(person.handle) · \(found.place)" as String).textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
            }
            Spacer(minLength: 0)
            score(found)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Parts

    private func score(_ found: FoundPerson) -> AnyView? {
        guard let main = model.fits[found.id].flatMap({ app.chosen($0).main }) else { return nil }
        return score(text: main.scoreText, good: main.verdict == .good).eraseToAnyView()
    }

    private func score(text: String, good: Bool) -> some View {
        let c = theme.colors
        return Text(text)
            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
            .foregroundStyle(good ? c.ok : c.fg)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(good ? c.okbg : c.fill))
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(model.posts) { post in
                Button { openPost(post) } label: {
                    Color.clear
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .overlay {
                            if case let .photos(photos) = post.media, let first = photos.first { MediaView(source: first) }
                        }
                        .clipped()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Post by @\(post.creator.handle)")
                .task { if post.id == model.posts.last?.id { await model.morePosts(app) } }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).textStyle(theme.type.h2).foregroundStyle(theme.colors.fg)
                .padding(.horizontal, 16)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .padding(.horizontal, 32).padding(.top, 12)
    }
}

private extension View {
    func eraseToAnyView() -> AnyView { AnyView(self) }
}
