import Foundation

enum AppConfig {
    /// Which services the app runs on. Mock data for now; switch to the
    /// backend-backed set once Core/Network is in place.
    static let services: AppServices = .mock

    /// The Go backend (backend/). Used once the network layer is added.
    static let apiBaseURL = URL(string: "http://localhost:8080/api/v1")!
}
