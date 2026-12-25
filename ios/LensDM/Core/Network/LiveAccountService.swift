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
        let handle, firstName, lastName, dateOfBirth, gender: String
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

    private nonisolated struct Seeking: Decodable, Sendable { let seeking: String }

    private nonisolated struct AccountData: Decodable, Sendable {
        struct Method: Decodable { let type: String }
        let loginMethods: [Method]
    }

    private func load() async throws -> AccountSnapshot {
        let profile: ProfileData = try await api.get("me/profile")
        async let settings: SettingsData = api.get("me/settings")
        async let seeking: Seeking = api.get("me/partner-preferences")
        async let account: AccountData = api.get("me")
        return try await snapshot(profile, settings: settings, seeking: seeking.seeking,
                                  logins: account.loginMethods.map(\.type.capitalized))
    }

    private func snapshot(_ p: ProfileData, settings s: SettingsData, seeking: String, logins: [String]) throws -> AccountSnapshot {
        guard let born = CalendarDay.date(from: p.dateOfBirth) else { throw APIError.unexpected }
        savedHeight = p.heightCm
        let me = MyProfile(
            handle: p.handle, firstName: p.firstName, lastName: p.lastName, gender: p.gender == "male" ? .male : .female,
            height: p.heightCm.map(Height.text) ?? "", community: p.community, tongue: .init(rawValue: p.motherTongue),
            education: p.education, job: p.job, city: p.city, bio: p.bio, seeking: seeking == "bride" ? .bride : .groom,
            followers: p.stats.followers, following: p.stats.following, totalLikes: p.stats.reactions,
            tint: MyProfile.blank.tint, photos: p.photos)
        return AccountSnapshot(profile: me, dateOfBirth: born, verified: p.verified, posts: p.stats.posts,
                               settings: AccountSettings(
                                   language: AppLanguage(rawValue: s.language) ?? .english,
                                   visibility: s.visibleTo == "verified" ? .verified : s.visibleTo == "matches" ? .matches : .everyone,
                                   paused: s.paused, notifyInterests: s.notifyInterests, notifyMessages: s.notifyMessages),
                               logins: logins)
    }

    func save(_ me: MyProfile, dateOfBirth: Date) async throws -> AccountSnapshot {
        var height: Int?
        let text = me.height.trimmingCharacters(in: .whitespaces)
        if let savedHeight, text == Height.text(savedHeight) {
            height = savedHeight
        } else if !text.isEmpty {
            guard let cm = Height.centimetres(text) else { throw InputProblem("Write your height like 5' 6\" or 168 cm.") }
            height = cm
        }
        let _: ProfileData = try await api.send("PUT", "me/profile", ProfileInput(
            handle: me.handle, firstName: me.firstName, lastName: me.lastName, dateOfBirth: CalendarDay.text(dateOfBirth),
            gender: me.gender == .male ? "male" : "female", heightCm: height, community: me.community,
            motherTongue: me.tongue?.rawValue ?? "", education: me.education, job: me.job, city: me.city, bio: me.bio))
        try await save(seeking: me.seeking)
        return try await load()
    }

    /// The server replaces all preferences at once, so the ones this app does
    /// not show yet are sent back as they were.
    func save(seeking: PartnerRole) async throws {
        let value = seeking == .bride ? "bride" : "groom"
        guard var all = try JSONSerialization.jsonObject(with: await api.send("GET", "me/partner-preferences")) as? [String: Any]
        else { throw APIError.unexpected }
        guard all["seeking"] as? String != value else { return }
        all["seeking"] = value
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

    // MARK: Photos

    private nonisolated struct Photos: Decodable, Sendable { let photos: [ProfilePhoto] }

    func addPhoto(_ jpeg: Data) async throws -> [ProfilePhoto] {
        struct UploadInput: Encodable { let purpose, contentType: String; let sizeBytes: Int }
        struct Upload: Decodable { let id: String; let url: URL }
        struct Headers: Decodable { let headers: [String: String] }
        struct Add: Encodable { let uploadId: String }

        let answer = try await api.send("POST", "uploads", json: JSONSerialization.data(withJSONObject:
            ["purpose": "profile_photo", "content_type": "image/jpeg", "size_bytes": jpeg.count]))
        guard let upload = try? JSONDecoder().decode(Upload.self, from: answer),
              let headers = try? JSONDecoder().decode(Headers.self, from: answer).headers else { throw APIError.unexpected }
        try await api.upload(jpeg, to: upload.url, headers: headers)
        let out: Photos = try await api.send("POST", "me/photos", Add(uploadId: upload.id))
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

    // Connected in a later step.
    func currentUser() async throws -> MyProfile { try await load().profile }
    func save(_ horoscope: Horoscope) async throws { throw APIError.unexpected }
    func submit(_ verification: Verification) async throws -> Verification.Status { throw APIError.unexpected }
}
