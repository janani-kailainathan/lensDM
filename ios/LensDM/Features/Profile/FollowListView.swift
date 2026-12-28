import SwiftUI

/// Me › Followers and Me › Following of a real account. `PeopleListView` is the
/// one for sample data.
struct FollowListView: View {
    let list: LiveSocialService.FollowList
    let openPerson: (Creator) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var people: [Creator]?
    @State private var next: String?
    @State private var shown: Request?
    @State private var problem: String?
    @State private var query = ""
    @State private var loadingMore = false

    private struct Request: Equatable {
        var query: String
        /// Someone was blocked, so the list changed.
        var blocks: Int
    }
    private var request: Request { .init(query: query.trimmingCharacters(in: .whitespacesAndNewlines), blocks: app.blocks) }

    var body: some View {
        FormPage {
            if let people, !people.isEmpty {
                GroupedSection {
                    ForEach(people, id: \.handle) { person in
                        row(person).task { if person.handle == people.last?.handle { await loadMore() } }
                    }
                }
            } else if let problem {
                note(problem)
                GroupedSection { Button("Try again") { Task { await load(request) } } }
            } else if people != nil {
                note(emptyText)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Name or username"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .refreshable { await load(request) }
        .pageHeader(list == .followers ? tr("Followers") : tr("Following"))
        .hidesTabBar()
        .task(id: request) {
            guard shown != request else { return } // back from a profile: keeps the place
            if shown != nil { try? await Task.sleep(for: .milliseconds(300)) } // still typing
            if !Task.isCancelled { await load(request) }
        }
    }

    private var emptyText: String {
        if let shown, !shown.query.isEmpty { return tr("Nobody found.") }
        return list == .followers ? tr("Nobody follows you yet.") : tr("You don't follow anyone yet.")
    }

    private func load(_ request: Request) async {
        guard let social = app.services.social else { return }
        do {
            let page = try await social.people(in: list, matching: request.query)
            guard !Task.isCancelled, request == self.request else { return }
            learn(page.people, page.followed)
            (people, next, shown, problem) = (page.people, page.next, request, nil)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            if shown == request { app.showError(error) } else { (people, problem) = (nil, error.localizedDescription) }
        }
    }

    private func loadMore() async {
        guard let social = app.services.social, let cursor = next, let shown, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await social.people(in: list, matching: shown.query, after: cursor), cursor == next else { return }
        learn(page.people, page.followed)
        let known = Set((people ?? []).map(\.handle))
        people?.append(contentsOf: page.people.filter { !known.contains($0.handle) })
        next = page.next
    }

    private func learn(_ people: [Creator], _ followed: Set<String>) {
        app.follows.subtract(people.map(\.handle))
        app.follows.formUnion(followed)
    }

    /// Someone unfollowed stays in the list until it loads again, to undo it.
    private func row(_ person: Creator) -> some View {
        let c = theme.colors, on = app.isFollowing(person)
        return HStack(spacing: 12) {
            Button { openPerson(person) } label: {
                HStack(spacing: 12) {
                    Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 48, photo: person.photo)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                            if person.isVerified {
                                Image(.verified).font(.system(size: 14)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                            }
                        }
                        Text("@\(person.handle)").textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            Button(on ? "Following" : list == .followers ? "Follow back" : "Follow") {
                Haptics.tap()
                app.setFollowing(person, !on)
            }
            .buttonStyle(.ld(on ? .tonal : .primary, size: .compact, fullWidth: false))
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .listRowBackground(Color.clear)
    }
}
