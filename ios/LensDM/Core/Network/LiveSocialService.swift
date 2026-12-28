import Foundation

/// Posts, reactions, follows, other people's profiles, and safety, on the
/// backend.
final class LiveSocialService {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    struct Page {
        var posts: [Post]
        /// Where the next page starts; nil at the end.
        var next: String?
        /// Handles of the authors that the person follows.
        var followed: Set<String>
    }

    // MARK: Reading

    /// Everyone's posts, newest first.
    func feed(after cursor: String? = nil) async throws -> Page { try await page("feed", after: cursor) }

    func posts(by profileID: String, after cursor: String? = nil) async throws -> Page {
        try await page("profiles/\(profileID)/posts", after: cursor)
    }

    private func page(_ path: String, after cursor: String?, query: [URLQueryItem] = []) async throws -> Page {
        let data: PageData = try await api.get(path, query: query + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []))
        return data.page()
    }

    /// The posts the user reacted to, latest reaction first.
    func likedPosts(after cursor: String? = nil) async throws -> Page {
        try await page("likes", after: cursor)
    }

    /// The posts the user saved, latest first.
    func savedPosts(after cursor: String? = nil) async throws -> Page {
        try await page("saved", after: cursor)
    }

    func save(_ on: Bool, _ postID: String) async throws {
        try await api.send(on ? "PUT" : "DELETE", "posts/\(postID)/save")
    }

    /// Keeps someone's posts out of the feed, or lets them back in.
    func mute(_ on: Bool, _ profileID: String) async throws {
        try await api.send(on ? "PUT" : "DELETE", "profiles/\(profileID)/mute")
    }

    func post(_ id: String) async throws -> Post {
        let data: PostData = try await api.get("posts/\(id)")
        return data.post()
    }

    struct ActivityPage {
        var items: [Activity]
        /// Not seen yet, on all pages.
        var new: Int
        var next: String?
        var followed: Set<String>
    }

    func activity(after cursor: String? = nil) async throws -> ActivityPage {
        struct Thumbnail: Decodable { let id: String; let photoUrl: String }
        struct Item: Decodable {
            let person: PostData.Author
            let others: Int
            let reaction: String?
            let post: Thumbnail?
            let new: Bool
            let createdAt: String
        }
        struct Output: Decodable { let activity: [Item]; let new: Int; let nextCursor: String? }
        let data: Output = try await api.get("activity", query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
        return ActivityPage(items: data.activity.map { item in
            Activity(person: item.person.creator(), others: item.others, reaction: item.reaction.flatMap(Reaction.init),
                     post: item.post.map { ($0.id, URL(string: $0.photoUrl)) }, isNew: item.new, at: item.createdAt,
                     date: (try? Date(item.createdAt, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
                         ?? (try? Date(item.createdAt, strategy: .iso8601)) ?? .now)
        }, new: data.new, next: data.nextCursor, followed: Set(data.activity.filter(\.person.followed).map(\.person.handle)))
    }

    /// Everything up to this moment, as `Activity.at` has it.
    func seenActivity(until: String) async throws {
        try await api.send("PUT", "activity/seen", json: JSONSerialization.data(withJSONObject: ["until": until]))
    }

    /// Text in the caption, a username or a #tag.
    func posts(matching query: String, after cursor: String? = nil) async throws -> Page {
        try await page("posts", after: cursor, query: [URLQueryItem(name: "q", value: query)])
    }

    /// Popular tags and posts, and the cities of the people who fit.
    func discover() async throws -> (tags: [String], cities: [String], popular: Page) {
        struct Output: Decodable { let tags, cities: [String]; let popular: [PostData] }
        let data: Output = try await api.get("discover")
        return (data.tags, data.cities, PageData(posts: data.popular, nextCursor: nil).page())
    }

    struct PeoplePage {
        var people: [FoundPerson]
        var next: String?
    }

    /// People who fit the preferences, newest first, or those a search finds.
    func people(_ filter: PeopleFilter, after cursor: String? = nil) async throws -> PeoplePage {
        struct Output: Decodable { let people: [CardData]; let nextCursor: String? }
        let values = ["q": filter.query.isEmpty ? nil : filter.query, "city": filter.city, "community": filter.community, "cursor": cursor,
                      "min_age": filter.ages.map { "\($0.range.lowerBound)" }, "max_age": filter.ages.map { "\($0.range.upperBound)" }]
        let data: Output = try await api.get("people", query: values.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } })
        return PeoplePage(people: data.people.map { card in
            FoundPerson(person: card.creator(), place: ["\(card.age)", card.city].filter { !$0.isEmpty }.joined(separator: " · "))
        }, next: data.nextCursor)
    }

    /// Who follows the user, or whom the user follows. Only they can see it.
    enum FollowList: String { case followers, following }
    func people(in list: FollowList, matching query: String, after cursor: String? = nil) async throws -> (people: [Creator], next: String?, followed: Set<String>) {
        struct Output: Decodable { let people: [PostData.Author]; let nextCursor: String? }
        let values = [("q", query.isEmpty ? nil : query), ("cursor", cursor)]
        let data: Output = try await api.get(list.rawValue, query: values.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } })
        return (data.people.map { $0.creator() }, data.nextCursor, Set(data.people.filter(\.followed).map(\.handle)))
    }

    func person(_ profileID: String) async throws -> Person {
        let data: PersonData = try await api.get("profiles/\(profileID)")
        return data.person()
    }

    // MARK: Acting

    /// Sets or removes a reaction. Returns how many other people reacted.
    func react(_ reaction: Reaction?, to postID: String) async throws -> Int {
        struct Input: Encodable { let reaction: String }
        struct Output: Decodable { let reactionCount: Int; let myReaction: String? }
        let path = "posts/\(postID)/reaction"
        let out: Output = if let reaction {
            try await api.send("PUT", path, Input(reaction: reaction.rawValue))
        } else {
            try await api.delete(path)
        }
        return out.reactionCount - (out.myReaction == nil ? 0 : 1)
    }

    /// Returns how many followers the person has now.
    func follow(_ on: Bool, _ profileID: String) async throws -> Int {
        struct Output: Decodable { let followers: Int }
        let path = "profiles/\(profileID)/follow"
        let out: Output = if on { try await api.put(path) } else { try await api.delete(path) }
        return out.followers
    }

    func publish(caption: String, photos: [Data], sound: Data?) async throws -> Post {
        struct Photo: Encodable { let uploadId: String; let width, height: Int }
        struct Input: Encodable { let caption: String; let photos: [Photo]; let audioUploadId: String? }
        var ready: [Photo] = []
        for jpeg in photos { // one at a time: kinder to slow connections
            guard let size = PhotoPreparer.size(of: jpeg) else { throw APIError.unexpected }
            let id = try await api.store(jpeg, for: "post_photo", type: "image/jpeg")
            ready.append(Photo(uploadId: id, width: size.width, height: size.height))
        }
        var audio: String?
        if let sound { audio = try await api.store(sound, for: "post_audio", type: "audio/mp4") }
        let data: PostData = try await api.send("POST", "posts", Input(caption: caption, photos: ready, audioUploadId: audio))
        return data.post()
    }

    func delete(_ postID: String) async throws { try await api.send("DELETE", "posts/\(postID)") }

    func block(_ profileID: String) async throws { try await api.send("PUT", "profiles/\(profileID)/block") }

    func unblock(_ profileID: String) async throws { try await api.send("DELETE", "profiles/\(profileID)/block") }

    nonisolated struct BlockedPerson: Decodable, Identifiable, Sendable { let id, handle, firstName: String }

    func blocked() async throws -> [BlockedPerson] {
        struct List: Decodable { let blocked: [BlockedPerson] }
        let list: List = try await api.get("me/blocks")
        return list.blocked
    }

    nonisolated struct MyReport: Decodable, Identifiable, Sendable {
        let id, handle, firstName, reason, status, createdAt: String
    }

    /// What the user reported, newest first.
    func reports() async throws -> [MyReport] {
        struct List: Decodable { let reports: [MyReport] }
        let list: List = try await api.get("me/reports")
        return list.reports
    }

    func report(_ profileID: String, post postID: String? = nil, message messageID: String? = nil, reason: ReportReason) async throws {
        var body = ["profile_id": profileID, "reason": reason.rawValue]
        body["post_id"] = postID
        body["message_id"] = messageID
        try await api.send("POST", "reports", json: JSONSerialization.data(withJSONObject: body))
    }

    // MARK: Requests and matches

    /// Requests that wait for an answer.
    func pendingRequests(_ direction: Interest.Direction) async throws -> [Interest] {
        let query = [URLQueryItem(name: "direction", value: direction == .received ? "received" : "sent")]
        return try await all { (page: InterestPage) in (page.interests, page.nextCursor) } from: { cursor in
            try await self.api.get("interests", query: query + cursor)
        }
        .filter { $0.status == "pending" }.map { $0.interest() }
    }

    func matches() async throws -> [MatchedPerson] {
        try await all { (page: MatchPage) in (page.matches, page.nextCursor) } from: { cursor in
            try await self.api.get("matches", query: cursor)
        }
        .map { $0.match() }
    }

    private func all<Page, Item>(_ read: (Page) -> ([Item], String?), from get: ([URLQueryItem]) async throws -> Page) async throws -> [Item] {
        var items: [Item] = [], cursor: [URLQueryItem] = []
        while true {
            let (more, next) = read(try await get(cursor))
            items += more
            guard let next else { return items }
            cursor = [URLQueryItem(name: "cursor", value: next)]
        }
    }

    func sendRequest(to profileID: String) async throws -> Interest {
        struct Input: Encodable { let profileId: String }
        let data: InterestData = try await api.send("POST", "interests", Input(profileId: profileID))
        return data.interest()
    }

    func accept(_ requestID: String) async throws -> MatchedPerson {
        let data: MatchData = try await api.post("interests/\(requestID)/accept")
        return data.match()
    }

    func decline(_ requestID: String) async throws { try await api.send("POST", "interests/\(requestID)/decline") }
    func withdraw(_ requestID: String) async throws { try await api.send("POST", "interests/\(requestID)/withdraw") }
    func unmatch(_ matchID: String) async throws { try await api.send("DELETE", "matches/\(matchID)") }

    func compatibility(with profileID: String) async throws -> Compatibility {
        let data: ReportData = try await api.get("profiles/\(profileID)/compatibility")
        return data.compatibility()
    }

    /// Someone's charts, or nil if they keep them private.
    func chart(of profileID: String) async throws -> MyChart? {
        struct Theirs: Decodable { let charts: HoroscopeData.Charts }
        do {
            let data: Theirs = try await api.get("profiles/\(profileID)/horoscope")
            return try data.charts.chart()
        } catch let error as APIError where error.code == "horoscope_private" {
            return nil
        }
    }

    /// By profile ID, for at most 50 people. Without those who gave no birth
    /// details or aren't the bride or groom the person looks for.
    func compatibility(with profileIDs: [String]) async throws -> [String: Compatibility] {
        struct People: Decodable { let people: [String: ReportData] }
        let data: People = try await api.get("compatibility", query: [URLQueryItem(name: "ids", value: profileIDs.joined(separator: ","))])
        return data.people.mapValues { $0.compatibility() }
    }

    /// People who fit the preferences, best first as this system sees it.
    func bestFits(by system: HoroscopeSystem) async throws -> [BestFit] {
        struct Fit: Decodable { let person: CardData; let compatibility: ReportData }
        struct People: Decodable { let people: [Fit] }
        let engine = ReportData.systems.first { $0.value == system }?.key
        let data: People = try await api.get("best-fits", query: [URLQueryItem(name: "engine", value: engine)])
        return data.people.map { BestFit(person: $0.person.creator(), summary: $0.person.summary, compatibility: $0.compatibility.compatibility()) }
    }

    // MARK: Answers

    nonisolated struct CardData: Decodable, Sendable {
        let id, handle, firstName, city, job: String
        let lastName: String?
        let verified: Bool
        let age: Int
        let photoUrl: URL?
    }

    fileprivate nonisolated struct InterestData: Decodable, Sendable {
        let id, direction, status: String
        let person: CardData
    }

    private nonisolated struct InterestPage: Decodable, Sendable {
        let interests: [InterestData]
        let nextCursor: String?
    }

    fileprivate nonisolated struct MatchData: Decodable, Sendable {
        let id, conversationId: String
        let person: CardData
    }

    private nonisolated struct MatchPage: Decodable, Sendable {
        let matches: [MatchData]
        let nextCursor: String?
    }

    fileprivate nonisolated struct ReportData: Decodable, Sendable {
        struct Factor: Decodable { let name, grade: String }
        struct Result: Decodable {
            let engine, status: String
            let score, maxScore: Double
            let verdict: String?
            let dealbreakersFailed: [String]?
            let factors: [Factor]?
        }
        let results: [Result]
    }

    fileprivate nonisolated struct PageData: Decodable, Sendable {
        let posts: [PostData]
        let nextCursor: String?
    }

    fileprivate nonisolated struct PostData: Decodable, Sendable {
        struct Author: Decodable {
            let id, handle, firstName: String
            let verified, followed, fits: Bool
            let photoUrl: URL?
        }
        struct Photo: Decodable { let url: URL }
        let id, caption: String
        let author: Author
        let photos: [Photo]
        let audioUrl: URL?
        let reactionCount: Int
        let myReaction: String?
        let hidden, saved: Bool
    }

    fileprivate nonisolated struct PersonData: Decodable, Sendable {
        struct Stats: Decodable { let followers, following, posts, reactions: Int }
        let id, handle, firstName, gender, community, motherTongue, education, job, city, bio: String
        let lastName: String?
        let verified, followed, muted, fits: Bool
        let age: Int
        let heightCm: Int?
        let photoUrls: [URL]
        let stats: Stats
    }
}

private extension LiveSocialService.PageData {
    func page() -> LiveSocialService.Page {
        .init(posts: posts.map { $0.post() }, next: nextCursor, followed: Set(posts.filter(\.author.followed).map(\.author.handle)))
    }
}

private extension LiveSocialService.PostData.Author {
    func creator() -> Creator {
        Creator(handle: handle, name: firstName, isVerified: verified, isFeatured: false,
                followers: 0, following: 0, totalLikes: 0, bio: "", tint: MyProfile.blank.tint, role: nil,
                profileID: id, photo: photoUrl, fits: fits)
    }
}

private extension LiveSocialService.PostData {
    func post() -> Post {
        return Post(id: id, creator: author.creator(), media: .photos(photos.map { .remote($0.url) }), caption: caption, tags: "", sound: "",
                    likeCount: reactionCount - (myReaction == nil ? 0 : 1), commentCount: 0, shareCount: 0,
                    myReaction: myReaction.flatMap(Reaction.init), isHidden: hidden, isSaved: saved, audio: audioUrl)
    }
}

extension LiveSocialService.CardData {
    var summary: String { ["\(age)", city, job].filter { !$0.isEmpty }.joined(separator: " · ") }

    func creator() -> Creator {
        Creator(handle: handle, name: [firstName, lastName ?? ""].filter { !$0.isEmpty }.joined(separator: " "),
                isVerified: verified, isFeatured: false, followers: 0, following: 0, totalLikes: 0, bio: "",
                tint: MyProfile.blank.tint, role: nil, profileID: id, photo: photoUrl)
    }
}

private extension LiveSocialService.InterestData {
    func interest() -> Interest {
        Interest(id: id, person: person.creator(), direction: direction == "received" ? .received : .sent,
                 status: .pending, note: person.summary, time: "")
    }
}

private extension LiveSocialService.MatchData {
    func match() -> MatchedPerson { MatchedPerson(id: id, conversationID: conversationId, person: person.creator(), summary: person.summary) }
}

private extension LiveSocialService.ReportData {
    nonisolated static let systems: [String: HoroscopeSystem] = ["VEDIC_VAKYA": .vakya, "VEDIC_THIRUKANITHAM": .thirukanitham,
                                                    "WESTERN_SYNASTRY": .astrology, "NUMEROLOGY": .numerology]

    /// Skips systems this version of the app doesn't know, and failed ones.
    func compatibility() -> Compatibility {
        Compatibility(results: results.compactMap { r in
            guard let system = Self.systems[r.engine], r.status != "ERROR" else { return nil }
            let verdict = r.verdict.flatMap(Compatibility.Verdict.init)
            return .init(system: system, score: r.score, maxScore: r.maxScore, verdict: verdict ?? .consult,
                         factors: (r.factors ?? []).compactMap { f in
                             Compatibility.Factor.Grade(rawValue: f.grade).map { .init(key: f.name, grade: $0) }
                         },
                         warnings: (r.dealbreakersFailed ?? []).map(Compatibility.warning),
                         isUnsupported: verdict == nil)
        })
    }
}

private extension LiveSocialService.PersonData {
    func person() -> Person {
        let name = [firstName, lastName ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        let creator = Creator(handle: handle, name: name, isVerified: verified, isFeatured: false,
                              followers: stats.followers, following: stats.following, totalLikes: stats.reactions, bio: bio,
                              tint: MyProfile.blank.tint, role: gender == "female" ? .bride : .groom,
                              profileID: id, photo: photoUrls.first, fits: fits)
        let facts = [("Community", community), ("Mother tongue", motherTongue), ("Education", education),
                     ("Height", heightCm.map(Height.text) ?? "")].filter { !$0.1.isEmpty }
        return Person(creator: creator, summary: ["\(age)", city, job].filter { !$0.isEmpty }.joined(separator: " · "),
                      facts: facts, photos: photoUrls, postCount: stats.posts, isFollowed: followed, isMuted: muted)
    }
}
