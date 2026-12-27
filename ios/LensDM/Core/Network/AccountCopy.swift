import Foundation

/// The server's last answers about the person's own account, so the app also
/// opens while the server can't be reached. It is kept as long as the sign-in
/// token: encrypted by iOS while the phone is locked, and not in backups.
final class AccountCopy {
    private let file: URL
    private var answers: [String: Data]

    init(baseURL: URL) {
        let name = "account-\(baseURL.host() ?? "")-\(baseURL.port ?? 0).plist"
        file = URL.applicationSupportDirectory.appending(path: name)
        answers = (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode([String: Data].self, from: $0) } ?? [:]
    }

    /// By the path of the request, such as "me/settings".
    subscript(path: String) -> Data? { answers[path] }

    /// Nil removes an answer. A failure only means that the app needs the
    /// server at the next start.
    func keep(_ new: [String: Data?]) {
        for (path, data) in new { answers[path] = data }
        guard let data = try? PropertyListEncoder().encode(answers) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = file
        try? url.setResourceValues(values)
    }

    func delete() {
        answers = [:]
        try? FileManager.default.removeItem(at: file)
    }
}
