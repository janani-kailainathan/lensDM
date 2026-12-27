import Foundation

/// The signed-in user's biodata (Me › Profile).
struct MyProfile: Hashable, Sendable {
    enum Gender: String, CaseIterable, Sendable { case male = "Male", female = "Female" }
    enum Tongue: String, CaseIterable, Sendable { case sinhala = "Sinhala", tamil = "Tamil", english = "English" }

    static let communities = [
        "Sinhala Buddhist", "Sinhala Christian", "Tamil Hindu", "Tamil Christian",
        "Muslim", "Burgher", "Other",
    ]

    /// On the server. Nil with sample data.
    var id: String? = nil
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
    var systems: Set<HoroscopeSystem> = Set(HoroscopeSystem.sample)
    var nameAtBirth: String
    var dateOfBirth: Date
    var timeOfBirth: Date
    var placeOfBirth: String
    /// The place with its position, for the server.
    var birthPlace: BirthPlace?
    /// False until the person chose a time. Only a real account asks.
    var timeIsSet = true
    /// File name of an uploaded written chart, if any.
    var uploadedChart: String?
    var visibility: Visibility = .accepted

    /// Everything the server needs for the charts.
    var isComplete: Bool {
        timeIsSet && birthPlace != nil && !nameAtBirth.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

struct BirthPlace: Hashable, Sendable {
    let name: String
    /// Such as Asia/Colombo.
    let timezone: String
    let latitude: Double
    let longitude: Double
}

/// A horoscope that the server has, with its charts.
struct SavedHoroscope {
    var details: Horoscope
    var chart: MyChart
}

/// ID verification (onboarding step 3, Me › Profile).
struct Verification: Hashable, Sendable {
    enum Document: String, CaseIterable, Sendable {
        case nic = "NIC", passport = "Passport", licence = "Driving licence"
        var needsBack: Bool { self != .passport }
    }

    enum Status: Sendable {
        case none, pending, verified, rejected
        var label: String {
            switch self {
            case .none: tr("Not verified")
            case .pending: tr("In review")
            case .verified: tr("Verified")
            case .rejected: tr("Try again")
            }
        }
    }

    var document: Document = .nic
    var hasFront = false
    var hasBack = false
    var hasSelfie = false
    var status: Status = .none
    /// Why the last request was turned down, in words for the person.
    var rejection: String?

    var isReady: Bool { hasFront && (!document.needsBack || hasBack) && hasSelfie }
}

/// A request to be verified, for the server.
struct IDSubmission {
    let isPassport: Bool
    /// Two letters.
    let country: String
    let number: String
    let front: Data
    let back: Data?
    let video: Data

    /// The same rules as the server's, so that mistakes show before uploading.
    func check() throws {
        let n = number.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        if isPassport {
            guard n.wholeMatch(of: /[A-Z0-9]{5,20}/) != nil else { throw InputProblem(tr("Check your passport number.")) }
        } else {
            guard n.wholeMatch(of: /[0-9]{9}[VX]|[0-9]{12}/) != nil else {
                throw InputProblem(tr("An NIC number has 12 digits, or 9 digits and V or X."))
            }
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    /// English, with the traditional horoscope words in Tamil and Sinhala.
    case multilingual = "mul", english = "en", tamil = "ta", sinhala = "si"
    var id: String { rawValue }
    /// What iOS knows it as.
    nonisolated var code: String { self == .multilingual ? "en" : rawValue }
    var native: String {
        switch self {
        case .multilingual: "Multilingual"
        case .english: "English"
        case .tamil: "தமிழ்"
        case .sinhala: "සිංහල"
        }
    }
    var english: String {
        switch self {
        case .multilingual: "English, with horoscope words in தமிழ் and සිංහල"
        case .english: "English"
        case .tamil: "Tamil"
        case .sinhala: "Sinhala"
        }
    }
}
