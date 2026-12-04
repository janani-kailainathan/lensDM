import Foundation

/// Opens a given screen on launch, like the prototype's "Jump to" buttons.
/// Pass it as a launch argument, e.g. `-ldScreen match`, from Xcode's scheme
/// editor or `xcrun simctl launch`. Ignored in release builds.
enum DebugJump: String, CaseIterable {
    case welcome, interests, horoscope, idcheck, language
    case feed, comments, match, profile, profile2, discover, activity, remix, share
    case create, duet, post
    case ask, inbox, chat
    case me, medetails, mehoroscope, settings
    case type

    static func fromLaunchArguments() -> DebugJump? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "ldScreen").flatMap(DebugJump.init(rawValue:))
        #else
        nil
        #endif
    }

    var startsInApp: Bool {
        switch self {
        case .welcome, .interests, .horoscope, .idcheck, .language: false
        default: true
        }
    }

    func apply(to app: AppModel) {
        app.debugJump = self
        switch self {
        case .welcome: app.onboardingStep = 0
        case .interests: app.onboardingStep = 1
        case .horoscope: app.onboardingStep = 2
        case .idcheck: app.onboardingStep = 3
        case .language: app.onboardingStep = 4
        case .discover: app.feed.tab = .discover
        case .ask: app.tab = .ask
        case .inbox, .chat: app.tab = .inbox
        case .me, .medetails, .mehoroscope, .settings, .type: app.tab = .me
        case .create: app.startCreate(.normal, source: nil)
        case .duet: app.startCreate(.duet, source: MockData.posts[1])
        case .post: app.startCreate(.normal, source: nil)
        default: break
        }
    }
}
