import Foundation

/// What the app finds when it starts, or after signing in.
enum AccountState {
    case signedOut
    /// Signed in, but "About you" is not filled in yet.
    case needsProfile
    /// Signed in, but the free month or plan has ended.
    case needsPlan
    case ready(AccountSnapshot)
}

/// The account as the server has it.
struct AccountSnapshot {
    var profile: MyProfile
    var dateOfBirth: Date
    var verified: Bool
    var posts: Int
    var settings: AccountSettings
    var preferences = MatchPreferences()
    /// Such as "Apple" and "Google".
    var logins: [String]
    /// Nil until birth details are saved.
    var horoscope: SavedHoroscope?
    var verification = Verification()
}

/// The settings that the server keeps.
struct AccountSettings: Hashable, Sendable {
    var language: AppLanguage
    var visibility: SettingsPrefs.Visibility
    var paused: Bool
    var notifyInterests: Bool
    var notifyMessages: Bool
    var contact = SettingsPrefs.Contact.verified
    var showActivity = true
    var hiddenWords: [String] = []
    var quietHours = false
}

/// One of the person's own photos. The first is the main one.
nonisolated struct ProfilePhoto: Identifiable, Hashable, Decodable, Sendable {
    let id: String
    let url: URL
    /// "pending" while a verified person's new photo waits for review.
    let status: String
}

/// A mistake in a form, in words for the person.
nonisolated struct InputProblem: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// A birthday: a day on the calendar, the same in every time zone.
enum CalendarDay {
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian) // also on phones set to another calendar
        c.timeZone = .current
        return c
    }

    static func text(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(from text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // Noon exists on every day, also where clocks change at midnight.
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// Nobody younger may join.
    static var latestBirthday: Date { calendar.date(byAdding: .year, value: -18, to: .now) ?? .now }

    /// Where the date picker starts: 1 January, 18 years ago.
    static var firstBirthday: Date {
        date(from: "\(calendar.component(.year, from: .now) - 18)-1-1") ?? latestBirthday
    }

    static func age(_ born: Date) -> Int { calendar.dateComponents([.year], from: born, to: .now).year ?? 0 }
}

/// A time on the clock, wherever that clock was.
enum ClockTime {
    static func text(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// Reads 06:42 and 06:42:00.
    static func date(from text: String, on day: Date) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: day)
    }
}

enum Height {
    /// 175 → 5' 9"
    static func text(_ centimetres: Int) -> String {
        let inches = Int((Double(centimetres) / 2.54).rounded())
        return "\(inches / 12)' \(inches % 12)\""
    }

    /// Reads 5' 9", 5'9, 5 ft 9, 175 and 175 cm.
    static func centimetres(_ text: String) -> Int? {
        let numbers = text.split { !$0.isASCII || !$0.isNumber }.compactMap { Int($0) }
        let cm: Int? = switch numbers.count {
        case 1 where numbers[0] >= 100: numbers[0]
        case 1: Int((Double(numbers[0]) * 30.48).rounded())
        case 2 where numbers[1] < 12: Int((Double(numbers[0] * 12 + numbers[1]) * 2.54).rounded())
        default: nil
        }
        return cm.flatMap { (100...250).contains($0) ? $0 : nil }
    }
}
