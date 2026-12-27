import SwiftUI
import Observation

/// Feed position, playback and per-post state (reactions, comments).
@Observable
final class FeedModel {
    /// How long each photo in a carousel stays up.
    static let photoSeconds: Double = 3.5

    private let services: AppServices

    private(set) var posts: [Post] = []
    private(set) var reports: [String: MatchReport] = [:]
    /// Public facts (age, city, job) for everyone, matched or not.
    private(set) var facts: [String: MatchFacts] = [:]
    /// True until the first page of posts arrives.
    private(set) var isLoading = true
    private(set) var comments: [String: [Comment]] = [:]

    var tab: FeedTab = .forYou
    var index = 0
    /// Playback position of each post, 0...1.
    var progress: [String: Double] = [:]
    /// Visible photo in each carousel.
    var photoIndex: [String: Int] = [:]
    var photoElapsed: Double = 0
    var paused = false
    /// Press-and-hold: plays at 2× and allows scrubbing.
    var holding = false
    var scrubbing = false
    var reactions: [String: Reaction] = [:]
    /// Posts whose caption is showing (the feed shows only the handle until tapped).
    var openCaptions: Set<String> = []
    /// Moves to the next post when one finishes (off in the prototype).
    var autoAdvance = false

    // Real posts
    /// Why the first page could not be loaded.
    private(set) var problem: String?
    /// Where the next page starts; nil at the end.
    private var next: String?
    private var loadingMore = false
    /// The first page arrived.
    private var started = false
    /// Changes when someone signs out, so a late answer isn't shown to the next person.
    private var session = 0
    private(set) var refreshing = false
    /// Posts whose reaction is on its way to the server.
    private var sending: Set<String> = []
    /// What the server has.
    private var savedReactions: [String: Reaction] = [:]
    /// How often the server learned of a new like, or one taken back.
    private(set) var likeChanges = 0
    private(set) var savedPosts: Set<String> = []
    /// How often a post was saved, or taken out.
    private(set) var saveChanges = 0
    /// How well the authors fit, by profile ID. Without the ones who can't be compared.
    private(set) var fits: [String: Compatibility] = [:]
    /// There are no scores because the person gave no birth details.
    private(set) var needsBirthDetails = false
    /// Authors the server was asked about.
    private var scored: Set<String> = []
    private var scoring = 0
    /// Set by AppModel: shows an error; learns who is followed.
    var onError: (Error) -> Void = { _ in }
    var onFollowed: (Set<String>) -> Void = { _ in }

    init(services: AppServices) {
        self.services = services
    }

    /// Loads the newest posts from the server, unless they are here already.
    func start() async {
        if services.social != nil, !started { await refresh() }
    }

    func refresh() async {
        guard let social = services.social, !refreshing else { return }
        let mine = session
        refreshing = true
        defer { if mine == session { refreshing = false } }
        if posts.isEmpty { isLoading = true }
        do {
            let page = try await social.feed()
            guard mine == session else { return }
            started = true
            learn(page)
            next = page.next
            problem = nil
            withAnimation(.easeOut(duration: 0.25)) { posts = page.posts }
            index = 0
            photoElapsed = 0
            Task { await score(again: true) }
        } catch is CancellationError { // the screen went away; it asks again
        } catch {
            guard mine == session else { return }
            if posts.isEmpty { problem = error.localizedDescription } else { onError(error) }
        }
        if mine == session { isLoading = false }
    }

    private func loadMoreIfNeeded() {
        guard let social = services.social, let cursor = next, !loadingMore, index >= posts.count - 4 else { return }
        loadingMore = true
        Task {
            // A failure is silent: the next swipe tries again.
            if let page = try? await social.feed(after: cursor), next == cursor {
                learn(page)
                next = page.next
                let known = Set(posts.map(\.id))
                posts += page.posts.filter { !known.contains($0.id) }
                Task { await score() }
            }
            loadingMore = false
        }
    }

    /// Loads the match scores of the authors in the feed: of the new ones, or of
    /// all of them after birth details or preferences changed. A failure is
    /// silent, since the posts are there: the next page or refresh tries again.
    func score(again: Bool = false) async {
        guard let social = services.social else { return }
        if again {
            scored = []
            scoring += 1 // answers still on their way are out of date
        }
        let mine = (session, scoring)
        var ids: [String] = []
        for id in posts.compactMap(\.creator.profileID) where scored.insert(id).inserted { ids.append(id) }
        for start in stride(from: 0, to: ids.count, by: 50) {
            let some = Array(ids[start..<min(start + 50, ids.count)])
            do {
                let new = try await social.compatibility(with: some)
                guard mine == (session, scoring) else { return }
                needsBirthDetails = false
                for id in some { fits[id] = new[id] }
            } catch {
                guard mine == (session, scoring) else { return }
                scored.subtract(some)
                if (error as? APIError)?.code == "birth_details_required" {
                    needsBirthDetails = true
                    fits = [:]
                }
            }
        }
    }

    /// Takes over what the server says about these posts. Also for the posts
    /// on a profile.
    func learn(_ page: LiveSocialService.Page) {
        for post in page.posts where !sending.contains(post.id) {
            savedReactions[post.id] = post.myReaction
            reactions[post.id] = post.myReaction
        }
        for post in page.posts {
            if post.isSaved { savedPosts.insert(post.id) } else { savedPosts.remove(post.id) }
        }
        onFollowed(page.followed)
    }

    func setSaved(_ post: Post, _ on: Bool) {
        if on { savedPosts.insert(post.id) } else { savedPosts.remove(post.id) }
        saveChanges += 1
    }

    /// The user's own new post, first in the feed.
    func insert(_ post: Post) {
        posts.insert(post, at: 0)
        select(.forYou)
    }

    func remove(where gone: (Post) -> Bool) {
        let current = posts.indices.contains(index) ? posts[index].id : nil
        posts.removeAll(where: gone)
        index = posts.firstIndex { $0.id == current } ?? min(index, max(posts.count - 1, 0))
        loadMoreIfNeeded()
    }

    /// Forgets everything of the person who signed out.
    func reset() {
        guard services.social != nil else { return }
        session += 1
        refreshing = false
        started = false
        posts = []
        next = nil
        problem = nil
        reactions = [:]
        savedReactions = [:]
        savedPosts = []
        (fits, scored, needsBirthDetails) = ([:], [], false)
        openCaptions = []
        photoIndex = [:]
        progress = [:]
        isLoading = true
        select(.forYou)
    }

    /// Sends the reaction, and once more if it changed in the meantime.
    private func sync(_ post: Post) {
        guard let social = services.social, sending.insert(post.id).inserted else { return }
        Task {
            while reactions[post.id] != savedReactions[post.id] {
                let wanted = reactions[post.id]
                do {
                    let others = try await social.react(wanted, to: post.id)
                    if (wanted == nil) != (savedReactions[post.id] == nil) { likeChanges += 1 }
                    savedReactions[post.id] = wanted
                    if let i = posts.firstIndex(where: { $0.id == post.id }) { posts[i].likeCount = others }
                } catch {
                    reactions[post.id] = savedReactions[post.id]
                    onError(error)
                }
            }
            sending.remove(post.id)
        }
    }

    /// Loads posts, everyone's public facts, and compatibility scores for the
    /// people who fit the user's preference (`seeking`). Everyone stays in
    /// the feed; only preferred people get a match chip and score.
    func load(myChart: MyChart, seeking: PartnerRole) async {
        guard services.social == nil else { return } // see start()
        if posts.isEmpty, let loaded = try? await services.feed.posts() {
            withAnimation(.easeOut(duration: 0.25)) { posts = loaded }
        }
        isLoading = false
        let creators = Dictionary(posts.map { ($0.creator.handle, $0.creator) }, uniquingKeysWith: { a, _ in a })
        var nextFacts: [String: MatchFacts] = [:]
        var nextReports: [String: MatchReport] = [:]
        for (handle, creator) in creators {
            if let f = try? await services.match.facts(for: handle) { nextFacts[handle] = f }
            guard creator.role == seeking else { continue }
            if let report = try? await services.match.report(for: handle, myChart: myChart) {
                nextReports[handle] = report
            }
        }
        facts = nextFacts
        reports = nextReports
    }

    /// Compatibility, only for people who fit the user's preference.
    func report(for creator: Creator) -> MatchReport? { reports[creator.handle] }

    func facts(for creator: Creator) -> MatchFacts? { facts[creator.handle] }

    /// Posts shown in the feed.
    func list(follows: Set<String>) -> [Post] { posts }

    func select(_ tab: FeedTab) {
        self.tab = tab
        index = 0
        paused = false
        photoElapsed = 0
    }

    func go(to newIndex: Int, in list: [Post]) {
        index = min(max(newIndex, 0), max(list.count - 1, 0))
        paused = false
        photoElapsed = 0
        loadMoreIfNeeded()
    }

    func showPhoto(_ i: Int, of post: Post) {
        photoIndex[post.id] = min(max(i, 0), post.media.photoCount - 1)
        photoElapsed = 0
    }

    /// Advances playback by `dt` seconds. Called ten times a second while the
    /// feed is on screen. Real video will report its own time instead.
    func tick(_ dt: Double, list: [Post]) {
        guard !paused, !scrubbing, list.indices.contains(index) else { return }
        let post = list[index]
        let speed = holding ? 2.0 : 1.0
        var p = (progress[post.id] ?? 0) + dt * speed / post.duration
        if p >= 1 {
            p = 0
            if autoAdvance, !holding, !post.media.isPhotos, index < list.count - 1 { index += 1 }
        }
        progress[post.id] = p

        if post.media.isPhotos {
            photoElapsed += dt
            if photoElapsed >= Self.photoSeconds {
                photoElapsed = 0
                let n = post.media.photoCount, i = photoIndex[post.id] ?? 0
                if i == n - 1, autoAdvance, index < list.count - 1 {
                    index += 1
                } else {
                    withAnimation(.smooth(duration: 0.34)) { photoIndex[post.id] = (i + 1) % n }
                }
            }
        }
    }

    // MARK: Reactions

    func toggleLove(_ post: Post) {
        reactions[post.id] = reactions[post.id] == nil ? .love : nil
        sync(post)
    }

    /// Double-tap: always ends liked (never un-likes).
    func love(_ post: Post) {
        if reactions[post.id] == nil { reactions[post.id] = .love }
        paused = false
        sync(post)
    }

    func pick(_ reaction: Reaction, for post: Post) {
        reactions[post.id] = reactions[post.id] == reaction ? nil : reaction
        sync(post)
    }

    // MARK: Comments

    func loadComments(for post: Post) async {
        guard comments[post.id] == nil else { return }
        comments[post.id] = (try? await services.feed.comments(for: post)) ?? []
    }

    func addComment(_ text: String, to post: Post) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let comment = Comment(id: UUID().uuidString, author: "You", text: t, time: "now", likes: 0, mine: true)
        comments[post.id, default: []].insert(comment, at: 0)
    }

    func toggleLike(_ comment: Comment, on post: Post) {
        guard let i = comments[post.id]?.firstIndex(where: { $0.id == comment.id }) else { return }
        comments[post.id]?[i].liked.toggle()
    }

    /// Comment count including the user's own new comments.
    func commentCount(_ post: Post) -> Int {
        post.commentCount + (comments[post.id]?.filter(\.mine).count ?? 0)
    }

    func likeCount(_ post: Post) -> Int {
        post.likeCount + (reactions[post.id] == nil ? 0 : 1)
    }

    func toggleCaption(_ post: Post) {
        if openCaptions.remove(post.id) == nil { openCaptions.insert(post.id) }
    }
}
