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

    private func page(_ path: String, after cursor: String?) async throws -> Page {
        let data: PageData = try await api.get(path, query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
        return Page(posts: data.posts.map { $0.post() }, next: data.nextCursor,
                    followed: Set(data.posts.filter(\.author.followed).map(\.author.handle)))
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

    func publish(caption: String, photos: [Data]) async throws -> Post {
        struct Photo: Encodable { let uploadId: String; let width, height: Int }
        struct Input: Encodable { let caption: String; let photos: [Photo] }
        var ready: [Photo] = []
        for jpeg in photos { // one at a time: kinder to slow connections
            guard let size = PhotoPreparer.size(of: jpeg) else { throw APIError.unexpected }
            let id = try await api.store(jpeg, for: "post_photo", type: "image/jpeg")
            ready.append(Photo(uploadId: id, width: size.width, height: size.height))
        }
        let data: PostData = try await api.send("POST", "posts", Input(caption: caption, photos: ready))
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

    func report(_ profileID: String, post postID: String?, reason: ReportReason) async throws {
        var body = ["profile_id": profileID, "reason": reason.rawValue]
        body["post_id"] = postID
        try await api.send("POST", "reports", json: JSONSerialization.data(withJSONObject: body))
    }

    // MARK: Answers

    fileprivate nonisolated struct PageData: Decodable, Sendable {
        let posts: [PostData]
        let nextCursor: String?
    }

    fileprivate nonisolated struct PostData: Decodable, Sendable {
        struct Author: Decodable {
            let id, handle, firstName: String
            let verified, followed: Bool
            let photoUrl: URL?
        }
        struct Photo: Decodable { let url: URL }
        let id, caption: String
        let author: Author
        let photos: [Photo]
        let reactionCount: Int
        let myReaction: String?
        let hidden: Bool
    }

    fileprivate nonisolated struct PersonData: Decodable, Sendable {
        struct Stats: Decodable { let followers, following, posts, reactions: Int }
        let id, handle, firstName, gender, community, motherTongue, education, job, city, bio: String
        let lastName: String?
        let verified, followed: Bool
        let age: Int
        let heightCm: Int?
        let photoUrls: [URL]
        let stats: Stats
    }
}

private extension LiveSocialService.PostData {
    func post() -> Post {
        let creator = Creator(handle: author.handle, name: author.firstName, isVerified: author.verified, isFeatured: false,
                              followers: 0, following: 0, totalLikes: 0, bio: "", tint: MyProfile.blank.tint, role: nil,
                              profileID: author.id, photo: author.photoUrl)
        return Post(id: id, creator: creator, media: .photos(photos.map { .remote($0.url) }), caption: caption, tags: "", sound: "",
                    likeCount: reactionCount - (myReaction == nil ? 0 : 1), commentCount: 0, shareCount: 0,
                    myReaction: myReaction.flatMap(Reaction.init), isHidden: hidden)
    }
}

private extension LiveSocialService.PersonData {
    func person() -> Person {
        let name = [firstName, lastName ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        let creator = Creator(handle: handle, name: name, isVerified: verified, isFeatured: false,
                              followers: stats.followers, following: stats.following, totalLikes: stats.reactions, bio: bio,
                              tint: MyProfile.blank.tint, role: gender == "female" ? .bride : .groom,
                              profileID: id, photo: photoUrls.first)
        let facts = [("Community", community), ("Mother tongue", motherTongue), ("Education", education),
                     ("Height", heightCm.map(Height.text) ?? "")].filter { !$0.1.isEmpty }
        return Person(creator: creator, summary: ["\(age)", city, job].filter { !$0.isEmpty }.joined(separator: " · "),
                      facts: facts, photos: photoUrls, postCount: stats.posts, isFollowed: followed)
    }
}
