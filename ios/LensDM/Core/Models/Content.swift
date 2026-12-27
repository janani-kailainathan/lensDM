import Foundation

/// Two colours for a placeholder (striped) image. Mock data only.
struct PlaceholderTint: Hashable, Sendable {
    var a: UInt32
    var b: UInt32
}

/// Where a photo or video comes from. Mock data uses `.placeholder`; real
/// posts from the backend use `.remote` with the CDN URL.
enum MediaSource: Hashable, Sendable {
    case placeholder(label: String, tint: PlaceholderTint)
    case remote(URL)
}

/// Which side of a marriage someone is: what they are, and who they want to meet.
enum PartnerRole: String, CaseIterable, Identifiable, Sendable {
    case bride = "Bride", groom = "Groom"
    var id: String { rawValue }
}

/// Someone on LensDM. Everyone on the app is looking to get married.
struct Creator: Identifiable, Hashable, Sendable {
    var id: String { handle }
    let handle: String
    let name: String
    let isVerified: Bool
    let isFeatured: Bool
    let followers: Int
    let following: Int
    let totalLikes: Int
    let bio: String
    /// Colours for the avatar and cover until real photos exist.
    let tint: PlaceholderTint
    /// Nil for the author of a real post, until their profile is loaded.
    let role: PartnerRole?
    /// Their ID on the server. Nil for sample people.
    var profileID: String? = nil
    var photo: URL? = nil
    /// Fits the user's match preferences, says the server.
    var fits = false

    var initial: String { String(name.prefix(1)) }
    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
}

enum PostMedia: Hashable, Sendable {
    /// A short video; `duration` in seconds.
    case video(MediaSource, duration: Double)
    /// A carousel of photos with a background sound.
    case photos([MediaSource])

    var isPhotos: Bool { if case .photos = self { true } else { false } }
    var photoCount: Int { if case let .photos(p) = self { p.count } else { 0 } }
}

struct Post: Identifiable, Hashable, Sendable {
    let id: String
    let creator: Creator
    let media: PostMedia
    let caption: String
    let tags: String
    let sound: String
    /// Without the user's own reaction, which FeedModel adds.
    var likeCount: Int
    var commentCount: Int
    var shareCount: Int
    /// From the server; FeedModel.reactions has the current one.
    var myReaction: Reaction? = nil
    /// By a moderator. Only the author still sees it.
    var isHidden = false
    /// From the server; FeedModel.savedPosts has the current state.
    var isSaved = false
    /// A sound someone recorded, on the server.
    var audio: URL? = nil

    /// "#galle #photography" as ["#galle", "#photography"].
    var tagList: [String] { tags.split(separator: " ").map(String.init) }

    var duration: Double {
        switch media {
        case let .video(_, duration): duration
        case let .photos(photos): Double(photos.count) * 3.5
        }
    }
}

struct Comment: Identifiable, Hashable, Sendable {
    let id: String
    let author: String
    let text: String
    let time: String
    var likes: Int
    var liked = false
    var mine = false
}

/// Reactions offered by holding the heart.
enum Reaction: String, CaseIterable, Identifiable, Sendable {
    case love, haha, wow, clap, aww

    var id: String { rawValue }

    var glyph: String {
        switch self {
        case .love: "\u{2665}\u{FE0E}"
        case .haha: "\u{263A}\u{FE0E}"
        case .wow: "\u{2726}"
        case .clap: "\u{273A}"
        case .aww: "\u{2741}"
        }
    }

    var label: String {
        switch self {
        case .love: tr("Love")
        case .haha: tr("Haha")
        case .wow: tr("Wow")
        case .clap: tr("Bravo")
        case .aww: tr("Aww")
        }
    }

    /// Which media colour the reaction is drawn in.
    enum Tone { case accent, plain, gold }
    var tone: Tone {
        switch self {
        case .love: .accent
        case .haha, .aww: .plain
        case .wow, .clap: .gold
        }
    }
}

struct Sound: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let posts: String
    let length: String
    let tint: PlaceholderTint
    let isHot: Bool
    let isForYou: Bool
}

/// What Home shows. Blind date and For You are the segments at the top;
/// Discover opens from the search button.
enum FeedTab: String, CaseIterable, Identifiable, Sendable {
    case blindDate, forYou, discover
    var id: String { rawValue }
    var label: String {
        switch self {
        case .blindDate: "Blind date"
        case .forYou: "For You"
        case .discover: "Discover"
        }
    }

    /// The segments in Home's top bar.
    static let segments: [FeedTab] = [.blindDate, .forYou]
}
