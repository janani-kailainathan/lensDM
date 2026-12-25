import Foundation

/// The signed-in user's biodata (Me › Profile).
struct MyProfile: Hashable, Sendable {
    enum Gender: String, CaseIterable, Sendable { case male = "Male", female = "Female" }
    enum Tongue: String, CaseIterable, Sendable { case sinhala = "Sinhala", tamil = "Tamil", english = "English" }

    static let communities = [
        "Sinhala Buddhist", "Sinhala Christian", "Tamil Hindu", "Tamil Christian",
        "Muslim", "Burgher", "Other",
    ]

    var handle: String
    var firstName: String
    var lastName: String
    var gender: Gender
    var height: String
    var community: String
    /// Nil until chosen.
    var tongue: Tongue?
    var education: String
    var job: String
    var city: String
    var bio: String
    /// Who they want to meet. Match chips and scores follow this.
    var seeking: PartnerRole
    var followers: Int
    var following: Int
    var totalLikes: Int
    var tint: PlaceholderTint
    var photos: [ProfilePhoto] = []

    var name: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }
    var initial: String { String(name.prefix(1)) }

    /// The same rule as the server's: 3 to 30 letters, digits, dots or
    /// underscores.
    var handleIsValid: Bool { handle.lowercased().wholeMatch(of: /[a-z0-9_.]{3,30}/) != nil }

    static let blank = MyProfile(
        handle: "", firstName: "", lastName: "", gender: .male, height: "", community: "", tongue: nil,
        education: "", job: "", city: "", bio: "", seeking: .bride, followers: 0, following: 0, totalLikes: 0,
        tint: MockData.me.tint)
}

/// Birth details for the horoscope (Me › Horoscope, onboarding step 2).
struct Horoscope: Hashable, Sendable {
    enum Visibility: String, CaseIterable, Sendable {
        case accepted = "Accepted matches"
        case verified = "All verified"
    }

    /// Systems shown in Me › Horoscope and on matches. Never empty.
    var systems: Set<HoroscopeSystem> = Set(HoroscopeSystem.allCases)
    var nameAtBirth: String
    var dateOfBirth: Date
    var timeOfBirth: Date
    var placeOfBirth: String
    /// File name of an uploaded written chart, if any.
    var uploadedChart: String?
    var visibility: Visibility = .accepted

    var isComplete: Bool { !placeOfBirth.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// ID verification (onboarding step 3, Me › Profile).
struct Verification: Hashable, Sendable {
    enum Document: String, CaseIterable, Sendable {
        case nic = "NIC", passport = "Passport", licence = "Driving licence"
        var needsBack: Bool { self != .passport }
    }

    enum Status: Sendable { case none, pending, verified }

    var document: Document = .nic
    var hasFront = false
    var hasBack = false
    var hasSelfie = false
    var status: Status = .none

    var isReady: Bool { hasFront && (!document.needsBack || hasBack) && hasSelfie }
}

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en", tamil = "ta", sinhala = "si"
    var id: String { rawValue }
    var native: String {
        switch self {
        case .english: "English"
        case .tamil: "தமிழ்"
        case .sinhala: "සිංහල"
        }
    }
    var english: String {
        switch self {
        case .english: "English"
        case .tamil: "Tamil"
        case .sinhala: "Sinhala"
        }
    }
}
