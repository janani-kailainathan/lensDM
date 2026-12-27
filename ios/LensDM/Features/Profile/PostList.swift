import Foundation

/// A private list of posts on the user's own profile: liked, or saved.
@Observable
final class PostList {
    typealias Fetch = (LiveSocialService, _ cursor: String?) async throws -> LiveSocialService.Page

    private(set) var posts: [Post] = []
    private(set) var problem: String?
    /// What the list was loaded for; nil before that.
    private(set) var loaded: String?
    private var next: String?
    private let fetch: Fetch

    init(_ fetch: @escaping Fetch) { self.fetch = fetch }

    func load(_ app: AppModel, for key: String) async {
        guard let social = app.services.social else { return }
        do {
            let first = try await fetch(social, nil)
            app.feed.learn(first)
            (posts, next, problem, loaded) = (first.posts, first.next, nil, key)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    func loadMore(_ app: AppModel) async {
        guard let social = app.services.social, let cursor = next,
              let page = try? await fetch(social, cursor), next == cursor else { return }
        app.feed.learn(page)
        next = page.next
        let known = Set(posts.map(\.id))
        posts += page.posts.filter { !known.contains($0.id) }
    }
}
