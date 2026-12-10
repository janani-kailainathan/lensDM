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

    init(services: AppServices) {
        self.services = services
    }

    /// Loads posts, everyone's public facts, and compatibility scores for the
    /// people who fit the user's preference (`seeking`). Everyone stays in
    /// the feed; only preferred people get a match chip and score.
    func load(myChart: MyChart, seeking: PartnerRole) async {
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
    }

    /// Double-tap: always ends liked (never un-likes).
    func love(_ post: Post) {
        if reactions[post.id] == nil { reactions[post.id] = .love }
        paused = false
    }

    func pick(_ reaction: Reaction, for post: Post) {
        reactions[post.id] = reactions[post.id] == reaction ? nil : reaction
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
