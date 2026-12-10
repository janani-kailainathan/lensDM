import Foundation

/// Opens a given screen on launch, like the prototype's "Jump to" buttons.
/// Pass it as a launch argument, e.g. `-ldScreen match`, from Xcode's scheme
/// editor or `xcrun simctl launch`. Ignored in release builds.
enum DebugJump: String, CaseIterable {
    case welcome, signup, language, aboutyou, horoscope, idcheck, interests
    case feed, comments, match, profile, profile2, discover, blinddate, blindcall, activity, remix, share
    case create, duet, post
    case ask, inbox, chat, horotab
    case me, medetails, mehoroscope, settings, people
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
        case .welcome, .signup, .language, .aboutyou, .horoscope, .idcheck, .interests: false
        default: true
        }
    }

    func apply(to app: AppModel) {
        app.debugJump = self
        switch self {
        case .welcome: app.onboardingStep = 0
        case .signup: app.signUpStage = .phone
        case .language: app.onboardingStep = 1
        case .aboutyou: app.onboardingStep = 2
        case .horoscope: app.onboardingStep = 3
        case .idcheck: app.onboardingStep = 4
        case .interests: app.onboardingStep = 5
        case .blinddate, .blindcall: app.feed.tab = .blindDate
        case .ask: app.assistantOpen = true
        case .horotab: app.tab = .horoscope
        case .inbox, .chat, .activity: app.tab = .inbox
        case .me, .medetails, .settings, .people, .type: app.tab = .me
        case .mehoroscope: app.tab = .horoscope
        case .create: app.startCreate(.normal, source: nil)
        case .duet: app.startCreate(.duet, source: MockData.posts[1])
        case .post: app.startCreate(.normal, source: nil)
        default: break
        }
    }
}
