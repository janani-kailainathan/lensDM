import SwiftUI

/// New followers and reactions of a real account.
@Observable
final class ActivityModel {
    private(set) var items: [Activity] = []
    private(set) var new = 0
    private(set) var isLoading = true
    private(set) var problem: String?
    private var next: String?
    private var loadingMore = false

    func load(_ app: AppModel) async {
        guard let social = app.services.social else { return }
        do {
            let page = try await social.activity()
            app.follows.formUnion(page.followed)
            (items, new, next, problem, isLoading) = (page.items, page.new, page.next, nil, false)
        } catch is CancellationError { // the page went away; it asks again
        } catch {
            if !Task.isCancelled { (problem, isLoading) = (error.localizedDescription, false) }
        }
    }

    func loadMore(_ app: AppModel) async {
        guard let social = app.services.social, let cursor = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await social.activity(after: cursor), cursor == next else { return }
        let known = Set(items.map(\.id))
        app.follows.formUnion(page.followed)
        items += page.items.filter { !known.contains($0.id) }
        next = page.next
    }

    /// The rows keep their mark until the next load, so that the person sees
    /// what is new.
    func markSeen(_ app: AppModel) async {
        guard new > 0, let newest = items.first, let social = app.services.social else { return }
        do {
            try await social.seenActivity(until: newest.at)
            new = 0
        } catch {} // stays new until the next time
    }
}

/// Inbox › Activity of a real account. `ActivityList` is the one for sample data.
struct LiveActivityView: View {
    let model: ActivityModel
    let openPerson: (Creator) -> Void
    let openPost: (Post) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var opening = false

    var body: some View {
        FormPage {
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if let problem = model.problem, model.items.isEmpty {
                note(problem)
                GroupedSection { Button("Try again") { Task { await load() } } }
            } else if model.items.isEmpty {
                note(tr("When someone follows you or reacts to your posts, you'll see it here."))
            } else {
                GroupedSection {
                    ForEach(model.items) { item in
                        row(item).task { if item.id == model.items.last?.id { await model.loadMore(app) } }
                    }
                }
            }
        }
        .refreshable { await load() }
        .pageHeader(tr("Activity"))
        .task { await load() }
        .onChange(of: app.blocks) { Task { await model.load(app) } }
    }

    private func load() async {
        await model.load(app)
        await model.markSeen(app)
    }

    private func row(_ item: Activity) -> some View {
        let c = theme.colors, person = item.person
        return HStack(spacing: 12) {
            Button { if let post = item.post { open(post.id) } else { openPerson(person) } } label: {
                HStack(spacing: 12) {
                    Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 48, photo: person.photo)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                            if person.isVerified {
                                Image(.verified).font(.system(size: 14)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                            }
                            if item.isNew {
                                Circle().fill(c.pri).frame(width: 8, height: 8).accessibilityLabel("New")
                            }
                        }
                        Text(text(item) + " · " + ChatTime.short(item.date))
                            .textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    if let photo = item.post?.photo {
                        MediaView(source: .remote(photo)).frame(width: 36, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            if item.post == nil {
                let on = app.isFollowing(person)
                Button(on ? "Following" : "Follow back") {
                    Haptics.tap()
                    app.setFollowing(person, !on)
                }
                .buttonStyle(.ld(on ? .tonal : .primary, size: .compact, fullWidth: false))
            }
        }
    }

    private func text(_ item: Activity) -> String {
        guard item.post != nil else { return tr("Started following you") }
        let glyph = item.reaction.map { $0.glyph + " " } ?? ""
        return glyph + (item.others == 0 ? tr("Reacted to your post") : tr("And \(item.others) more reacted to your post"))
    }

    private func open(_ postID: String) {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            do {
                if let post = try await app.services.social?.post(postID) {
                    app.feed.learn(.init(posts: [post], next: nil, followed: []))
                    openPost(post)
                }
            } catch { app.showError(error) }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .listRowBackground(Color.clear)
    }
}
