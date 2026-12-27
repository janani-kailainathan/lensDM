import Foundation

/// The signed-in person's account on the backend.
final class LiveAccountService: AccountService {
    private let api: APIClient
    /// The height as the server has it, because the app shows feet and
    /// inches, which are less exact.
    private var savedHeight: Int?

    init(api: APIClient) { self.api = api }

    var isLive: Bool { true }

    func onSignedOut(_ action: @escaping () -> Void) { api.onSignedOut = action }

    // Phone sign-in is not offered at launch.
    func requestCode(phone: String) async throws { throw APIError.unexpected }
    func verifyCode(_ code: String, phone: String) async throws -> Bool { false }

    // MARK: Signing in and out

    func restore() async throws -> AccountState {
        guard api.token != nil else { return .signedOut }
        do {
            return .ready(try await load())
        } catch let error as APIError where error.code == "profile_required" {
            return .needsProfile
        } catch let error as APIError where error.code == "plan_required" {
            return .needsPlan
        } catch let error as APIError where error.code == "unauthenticated" {
            return .signedOut
        }
    }

    func signInForTesting(name: String) async throws -> AccountState {
        struct Input: Encodable { let name: String }
        struct Output: Decodable { let token: String }
        let out: Output = try await api.send("POST", "auth/dev", Input(name: name))
        api.signIn(token: out.token)
        return try await restore()
    }

    func signOut() async {
        // The phone forgets the token even if the server can't be reached.
        _ = try? await api.send("POST", "auth/sign-out")
        api.forgetToken()
    }

    func deleteAccount() async throws {
        try await api.send("DELETE", "me")
        api.forgetToken()
    }

    // MARK: Profile

    private nonisolated struct ProfileData: Decodable, Sendable {
        struct Stats: Decodable { let followers, following, posts, reactions: Int }
        let verified: Bool
        let id, handle, firstName, lastName, dateOfBirth, gender: String
        let heightCm: Int?
        let community, motherTongue, education, job, city, bio: String
        let photos: [ProfilePhoto]
        let stats: Stats
    }

    private nonisolated struct ProfileInput: Encodable, Sendable {
        let handle, firstName, lastName, dateOfBirth, gender: String
        let heightCm: Int?
        let community, motherTongue, education, job, city, bio: String
    }

    private nonisolated struct SettingsData: Codable, Sendable {
        let language, visibleTo: String
        let paused, notifyInterests, notifyMessages: Bool
    }

    private nonisolated struct PreferencesData: Decodable, Sendable {
        let seeking: String
        let minAge, maxAge: Int
        let communities: [String]
    }

    private nonisolated struct AccountData: Decodable, Sendable {
        struct Method: Decodable { let type: String }
        let loginMethods: [Method]
    }

    private func load() async throws -> AccountSnapshot {
        let profile: ProfileData = try await api.get("me/profile")
        async let settings: SettingsData = api.get("me/settings")
        async let preferences: PreferencesData = api.get("me/partner-preferences")
        async let account: AccountData = api.get("me")
        async let horoscope = loadHoroscope()
        async let verification = verification()
        var out = try await snapshot(profile, settings: settings, preferences: preferences,
                                     logins: account.loginMethods.map(\.type.capitalized))
        out.horoscope = try await horoscope
        out.verification = try await verification
        return out
    }

    private func snapshot(_ p: ProfileData, settings s: SettingsData, preferences: PreferencesData, logins: [String]) throws -> AccountSnapshot {
        guard let born = CalendarDay.date(from: p.dateOfBirth) else { throw APIError.unexpected }
        savedHeight = p.heightCm
        let me = MyProfile(
            id: p.id, handle: p.handle, firstName: p.firstName, lastName: p.lastName, gender: p.gender == "male" ? .male : .female,
            height: p.heightCm.map(Height.text) ?? "", community: p.community, tongue: .init(rawValue: p.motherTongue),
            education: p.education, job: p.job, city: p.city, bio: p.bio, seeking: preferences.seeking == "bride" ? .bride : .groom,
            followers: p.stats.followers, following: p.stats.following, totalLikes: p.stats.reactions,
            tint: MyProfile.blank.tint, photos: p.photos)
        return AccountSnapshot(profile: me, dateOfBirth: born, verified: p.verified, posts: p.stats.posts,
                               settings: AccountSettings(
                                   language: AppLanguage(rawValue: s.language) ?? .english,
                                   visibility: s.visibleTo == "verified" ? .verified : s.visibleTo == "matches" ? .matches : .everyone,
                                   paused: s.paused, notifyInterests: s.notifyInterests, notifyMessages: s.notifyMessages),
                               preferences: MatchPreferences(minAge: preferences.minAge, maxAge: min(preferences.maxAge, MatchPreferences.ages.upperBound),
                                                             communities: preferences.communities),
                               logins: logins)
    }

    func save(_ me: MyProfile, dateOfBirth: Date) async throws -> AccountSnapshot {
        var height: Int?
        let text = me.height.trimmingCharacters(in: .whitespaces)
        if let savedHeight, text == Height.text(savedHeight) {
            height = savedHeight
        } else if !text.isEmpty {
            guard let cm = Height.centimetres(text) else { throw InputProblem(tr("Write your height like 5' 6\" or 168 cm.")) }
            height = cm
        }
        let _: ProfileData = try await api.send("PUT", "me/profile", ProfileInput(
            handle: me.handle, firstName: me.firstName, lastName: me.lastName, dateOfBirth: CalendarDay.text(dateOfBirth),
            gender: me.gender == .male ? "male" : "female", heightCm: height, community: me.community,
            motherTongue: me.tongue?.rawValue ?? "", education: me.education, job: me.job, city: me.city, bio: me.bio))
        try await save(seeking: me.seeking)
        return try await load()
    }

    func save(seeking: PartnerRole) async throws {
        try await changePreferences(["seeking": seeking == .bride ? "bride" : "groom"])
    }

    func save(_ p: MatchPreferences) async throws {
        try await changePreferences(["min_age": p.minAge, "max_age": p.maxAge, "communities": p.communities])
    }

    /// The server replaces all preferences at once, so the ones this app does
    /// not show yet are sent back as they were.
    private func changePreferences(_ changes: [String: Any]) async throws {
        guard var all = try JSONSerialization.jsonObject(with: await api.send("GET", "me/partner-preferences")) as? [String: Any]
        else { throw APIError.unexpected }
        all.merge(changes) { _, new in new }
        try await api.send("PUT", "me/partner-preferences", json: JSONSerialization.data(withJSONObject: all))
    }

    func save(_ s: AccountSettings) async throws {
        let visibleTo = switch s.visibility {
        case .everyone: "everyone"
        case .verified: "verified"
        case .matches: "matches"
        }
        let _: SettingsData = try await api.send("PUT", "me/settings", SettingsData(
            language: s.language.rawValue, visibleTo: visibleTo, paused: s.paused,
            notifyInterests: s.notifyInterests, notifyMessages: s.notifyMessages))
    }

    func exportData() async throws -> Data { try await api.send("GET", "me/export") }

    // MARK: Photos

    private nonisolated struct Photos: Decodable, Sendable { let photos: [ProfilePhoto] }

    func addPhoto(_ jpeg: Data) async throws -> [ProfilePhoto] {
        struct Add: Encodable { let uploadId: String }
        let id = try await api.store(jpeg, for: "profile_photo", type: "image/jpeg")
        let out: Photos = try await api.send("POST", "me/photos", Add(uploadId: id))
        return out.photos
    }

    func removePhoto(_ id: String) async throws -> [ProfilePhoto] {
        let data = try await api.send("DELETE", "me/photos/" + id)
        guard let out = try? JSONDecoder().decode(Photos.self, from: data) else { throw APIError.unexpected }
        return out.photos
    }

    func orderPhotos(_ ids: [String]) async throws -> [ProfilePhoto] {
        struct Order: Encodable { let photoIds: [String] }
        let out: Photos = try await api.send("PUT", "me/photos/order", Order(photoIds: ids))
        return out.photos
    }

    // MARK: Horoscope

    private func loadHoroscope() async throws -> SavedHoroscope? {
        do {
            let data: HoroscopeData = try await api.get("me/horoscope")
            return try data.saved()
        } catch let error as APIError where error.code == "not_found" {
            return nil
        }
    }

    func save(_ horoscope: Horoscope) async throws -> SavedHoroscope? {
        let data: HoroscopeData = try await api.send("PUT", "me/horoscope", HoroscopeInput(horoscope))
        return try data.saved()
    }

    // MARK: ID check

    private nonisolated struct VerificationData: Decodable, Sendable {
        struct Request: Decodable { let status: String; let reason: String? }
        let verified: Bool
        let request: Request?

        func state() -> Verification {
            var v = Verification()
            switch request?.status {
            case _ where verified: v.status = .verified
            case "pending": v.status = .pending
            case "rejected":
                v.status = .rejected
                v.rejection = Self.explain(request?.reason)
            default: break
            }
            return v
        }

        private static func explain(_ reason: String?) -> String {
            switch reason {
            case "document_unclear": tr("The photo of your ID was unclear or cut off.")
            case "document_mismatch": tr("Your ID did not match the number you typed or the name on your profile.")
            case "date_of_birth_mismatch": tr("The birthday on your ID is not the one on your profile.")
            case "selfie_unclear": tr("The video was unclear, or you did not turn your head.")
            case "wrong_code": tr("The code in the video was not the right one.")
            case "selfie_mismatch": tr("The person in the video did not look like the person on the ID.")
            case "photos_mismatch": tr("Your profile photos seem to show someone else.")
            case "document_in_use": tr("You are already verified on another account.")
            default: tr("We could not accept this request.")
            }
        }
    }

    func verification() async throws -> Verification {
        let data: VerificationData = try await api.get("me/verification")
        return data.state()
    }

    func verificationCode() async throws -> String {
        struct Code: Decodable { let code: String }
        let data = try await api.send("POST", "me/verification/code")
        guard let out = try? JSONDecoder().decode(Code.self, from: data) else { throw APIError.unexpected }
        return out.code
    }

    func submit(_ id: IDSubmission) async throws -> Verification {
        struct Input: Encodable { let documentType, country, documentNumber, frontUploadId, backUploadId, videoUploadId: String }
        try id.check()
        async let front = api.store(id.front, for: "verification_photo", type: "image/jpeg")
        async let video = api.store(id.video, for: "verification_video", type: "video/mp4")
        var back = ""
        if let file = id.back { back = try await api.store(file, for: "verification_photo", type: "image/jpeg") }
        let data: VerificationData = try await api.send("POST", "me/verification", Input(
            documentType: id.isPassport ? "passport" : "ic", country: id.country, documentNumber: id.number,
            frontUploadId: front, backUploadId: back, videoUploadId: video))
        return data.state()
    }

    func currentUser() async throws -> MyProfile { try await load().profile }
    /// Only the sample data has this one.
    func submit(_ verification: Verification) async throws -> Verification.Status { throw APIError.unexpected }
}
