import Foundation

/// A failed request, with a text for the person.
enum APIError: LocalizedError, Equatable {
    /// No connection, or the server did not answer.
    case offline
    /// The server refused. `code` never changes; see the backend README.
    case server(status: Int, code: String)
    /// The answer made no sense.
    case unexpected

    var code: String? { if case let .server(_, code) = self { code } else { nil } }

    var errorDescription: String? {
        switch self {
        case .offline: return tr("Can't reach LensDM. Check your connection.")
        case .unexpected: return tr("Something went wrong. Please try again.")
        case let .server(_, code):
            switch code {
            case "unauthenticated": return tr("Please sign in again.")
            case "account_not_active", "account_banned": return tr("This account is suspended.")
            case "handle_taken": return tr("That username is taken. Try another one.")
            case "underage": return tr("You must be 18 or over.")
            case "locked_after_verification": return tr("Your name, birthday and gender can't change once you're verified.")
            case "photo_limit": return tr("You can have up to 6 photos.")
            case "file_not_allowed": return tr("This photo can't be used. Try another one.")
            case "profile_photo_required": return tr("Add a profile photo first.")
            case "verification_code_expired": return tr("The code has expired. Please record the video again.")
            case "verification_pending": return tr("We're still checking your last request.")
            case "already_verified": return tr("You're already verified with this kind of ID.")
            case "rate_limited", "too_many_uploads": return tr("Too many tries. Please wait a while.")
            case "plan_required": return tr("Your free month or plan has ended.")
            case "purchase_in_use": return tr("This subscription belongs to another LensDM account.")
            case "invalid_purchase": return tr("This purchase can't be confirmed.")
            case "daily_limit_reached": return tr("You've reached today's limit. Try again tomorrow.")
            case "verification_required": return tr("Get verified first.")
            case "already_matched": return tr("You're already matched.")
            case "chat_unavailable": return tr("This person can't chat until they are verified again.")
            case "interest_pending": return tr("They haven't answered your last request yet.")
            case "interest_already_received": return tr("This person already sent you an interest.")
            case "interest_too_soon": return tr("You can't ask this person again yet.")
            case "interest_only_fits": return tr("This person only accepts interests from people who fit their preferences.")
            case "interest_closed": return tr("This request was already answered or taken back.")
            case "not_found": return tr("This is no longer available.")
            case "invalid_request": return tr("Please check what you entered.")
            default: return tr("Something went wrong. Please try again.")
            }
        }
    }
}

/// Talks to the Go backend (backend/docs/openapi.yaml).
final class APIClient {
    /// Called when the server no longer accepts the token.
    var onSignedOut: (() -> Void)?
    /// Called when the free month or the plan has ended.
    var onPlanRequired: (() -> Void)?

    private let baseURL: URL
    private let keychain: Keychain
    private let session: URLSession
    private(set) var token: String?
    /// Lives and ends with the token.
    let copy: AccountCopy

    init(baseURL: URL) {
        self.baseURL = baseURL
        keychain = Keychain(service: "lensdm " + baseURL.absoluteString)
        token = keychain.read()
        copy = AccountCopy(baseURL: baseURL)
        if token == nil { copy.delete() }
        let config = URLSessionConfiguration.ephemeral // answers are private: only AccountCopy keeps some
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    func signIn(token: String) {
        copy.delete()
        self.token = token
        keychain.save(token)
    }

    func forgetToken() {
        token = nil
        keychain.delete()
        copy.delete()
    }

    /// A WebSocket. It has no time limit of its own, because it is quiet for long.
    func socket(_ path: String) -> URLSessionWebSocketTask {
        var parts = URLComponents(url: baseURL.appending(path: "v1/" + path), resolvingAgainstBaseURL: false)!
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        var request = URLRequest(url: parts.url!)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return Self.sockets.webSocketTask(with: request)
    }

    private static let sockets: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 7 * 24 * 3600
        return URLSession(configuration: config)
    }()

    static func decoded<T: Decodable>(_ type: T.Type, _ data: Data) -> T? { try? decoder.decode(type, from: data) }

    static func encoded(_ body: some Encodable) throws -> Data { try encoder.encode(body) }

    // MARK: Requests

    func get<Out: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Out {
        try decode(await send("GET", path, query: query))
    }

    func post<Out: Decodable>(_ path: String) async throws -> Out { try decode(await send("POST", path)) }

    func put<Out: Decodable>(_ path: String) async throws -> Out { try decode(await send("PUT", path)) }

    func delete<Out: Decodable>(_ path: String) async throws -> Out { try decode(await send("DELETE", path)) }

    func send<Out: Decodable>(_ method: String, _ path: String, _ body: some Encodable) async throws -> Out {
        try decode(await send(method, path, json: Self.encoder.encode(body)))
    }

    /// The plain request behind the others.
    @discardableResult
    func send(_ method: String, _ path: String, query: [URLQueryItem] = [], json: Data? = nil) async throws -> Data {
        var url = baseURL.appending(path: "v1/" + path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if method == "GET" { request.timeoutInterval = 10 } // nothing is lost by asking again
        request.httpBody = json
        if json != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let used = token
        if let used { request.setValue("Bearer " + used, forHTTPHeaderField: "Authorization") }
        let (data, status) = try await perform { try await session.data(for: request) }
        guard !(200..<300).contains(status) else { return data }
        let code = (try? Self.decoder.decode(ErrorBody.self, from: data))?.error.code ?? ""
        // Only if nobody signed in again while this was on its way.
        if status == 401, used != nil, used == token {
            forgetToken()
            onSignedOut?()
        }
        if code == "plan_required", used == token { onPlanRequired?() }
        throw APIError.server(status: status, code: code)
    }

    /// Stores a file and returns the ID to use it with.
    func store(_ file: Data, for purpose: String, type: String) async throws -> String {
        struct Upload: Decodable { let id: String; let url: URL; let headers: [String: String] }
        let answer = try await send("POST", "uploads", json: JSONSerialization.data(withJSONObject:
            ["purpose": purpose, "content_type": type, "size_bytes": file.count]))
        // A plain decoder, because the usual one would change the header names.
        guard let link = try? JSONDecoder().decode(Upload.self, from: answer) else { throw APIError.unexpected }
        try await upload(file, to: link.url, headers: link.headers)
        return link.id
    }

    /// Sends a file straight to storage, with a link from `POST /v1/uploads`.
    private func upload(_ data: Data, to url: URL, headers: [String: String]) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        for (name, value) in headers where name.lowercased() != "content-length" { // set by iOS
            request.setValue(value, forHTTPHeaderField: name)
        }
        let (_, status) = try await perform { try await session.upload(for: request, from: data) }
        guard (200..<300).contains(status) else { throw APIError.unexpected }
    }

    private func perform(_ work: () async throws -> (Data, URLResponse)) async throws -> (Data, Int) {
        do {
            let (data, response) = try await work()
            guard let http = response as? HTTPURLResponse else { throw APIError.unexpected }
            return (data, http.statusCode)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw APIError.offline
        }
    }

    private func decode<Out: Decodable>(_ data: Data) throws -> Out {
        do { return try Self.decoder.decode(Out.self, from: data) } catch { throw APIError.unexpected }
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
}
