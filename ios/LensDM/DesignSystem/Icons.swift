import SwiftUI

/// Every icon the app uses, mapped to SF Symbols.
///
/// The prototype uses Google's Material Symbols; on iOS, SF Symbols match the
/// system's weights, scale with Dynamic Type and read well with VoiceOver.
/// The case names follow the Material names so the two are easy to compare.
/// To change an icon everywhere, change it here.
enum Icon: String {
    /// An interest in a person. Hearts are for liking a post. Our own symbol,
    /// in Assets, because SF Symbols has no wedding ring.
    case interest = "wedding.ring"

    // Feed
    case favorite = "heart.fill"
    case favoriteOutline = "heart"
    case chatBubble = "message.fill"
    case remix = "rectangle.split.2x1.fill"
    case share = "arrowshape.turn.up.right.fill"
    case musicNote = "music.note"
    case photoLibrary = "photo.on.rectangle.angled"
    case play = "play.fill"
    case playCircle = "play.circle.fill"
    case pause = "pause.fill"
    case fastForward = "forward.fill"
    case verified = "checkmark.seal.fill"
    case add = "plus"
    case check = "checkmark"
    case groom = "figure.stand"
    case bride = "figure.stand.dress"
    case notifications = "bell"
    case search = "magnifyingglass"
    case cancel = "xmark.circle.fill"
    case close = "xmark"

    // Navigation
    case back = "chevron.left"
    case chevronRight = "chevron.right"
    case expandMore = "chevron.down"
    case arrowForward = "arrow.right"
    case arrowUpward = "arrow.up"
    case moreHoriz = "ellipsis"
    case menu = "line.3.horizontal"

    // Tabs
    case home = "house"
    case homeFill = "house.fill"
    case sparkles = "sparkles"
    case forum = "message"
    case person = "person"
    case personFill = "person.fill"
    case moonStars = "moon.stars"
    case moonStarsFill = "moon.stars.fill"
    /// Material's nights_stay: the Horoscope tab and rows.
    case nightsStay = "cloud.moon"

    // Profile
    case edit = "pencil"
    case personAdd = "person.badge.plus"
    case iosShare = "square.and.arrow.up"
    case mail = "envelope"
    case star = "star.fill"
    case horoscope = "sun.max.fill"
    case gridView = "square.grid.3x3.fill"
    case badge = "person.text.rectangle"
    case lock = "lock"

    // Match
    case error = "exclamationmark.circle"
    case checkCircle = "checkmark.circle.fill"
    case cancelCircle = "xmark.circle"

    // Inbox and assistant
    case editSquare = "square.and.pencil"
    case notes = "text.alignleft"
    case incognito = "eye.slash"
    case incognitoFill = "eye.slash.fill"
    case copy = "doc.on.doc"
    case videocam = "video"
    case mic = "mic"
    case micOff = "mic.slash"
    case voice = "waveform"
    case movie = "film"

    // Share sheet
    case link = "link"
    case send = "paperplane"
    case download = "arrow.down.to.line"
    case notForMe = "heart.slash"
    case flag = "flag.fill"
    case snowflake = "snowflake"

    // Remix
    case stitch = "scissors"
    case greenScreen = "person.crop.rectangle"

    // Camera
    case flipCamera = "arrow.triangle.2.circlepath.camera"
    case flashOn = "bolt.fill"
    case flashOff = "bolt.slash"
    case timer = "timer"
    case beauty = "wand.and.sparkles"
    case backspace = "delete.left"
    case bookmark = "bookmark"
    case bookmarkFill = "bookmark.fill"
    case equalizer = "chart.bar.fill"
    case globe = "globe"

    // Onboarding
    case smartphone = "iphone"
    case apple = "apple.logo"
    case upload = "arrow.up.doc"
    case document = "doc.text"
    case face = "face.smiling"
    case idCard = "person.text.rectangle.fill"
    /// Material's flip: a card split down the middle.
    case flip = "rectangle.split.2x1"
    case hourglass = "hourglass"
    case shieldWarning = "exclamationmark.shield"
    case settings = "gearshape"
    case unfold = "chevron.up.chevron.down"
    case clock = "clock"
}

extension Image {
    init(_ icon: Icon) { self.init(symbol: icon.rawValue) }
    /// An SF Symbol, or our own wedding ring.
    init(symbol: String) {
        if symbol == Icon.interest.rawValue { self.init(symbol) } else { self.init(systemName: symbol) }
    }
}
