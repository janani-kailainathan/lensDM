import Foundation

enum AppConfig {
    /// The prototype's sample data, without a server: `-ldMock YES`, or any
    /// `-ldScreen` (see DebugJump). Debug builds only.
    static var usesMock: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "ldMock") || DebugJump.fromLaunchArguments() != nil
        #else
        false
        #endif
    }

    /// The Go backend. Debug builds use the one on this Mac (`make run` in
    /// backend/), which a real iPhone reaches by its name on the Wi-Fi
    /// (`make phone`).
    static var apiURL: URL {
        #if DEBUG
        if let custom = UserDefaults.standard.string(forKey: "ldAPI").flatMap(URL.init(string:)) { return custom }
        return URL(string: "http://\(macHost):8080")!
        #else
        return URL(string: "https://api.lensdm.com")!
        #endif
    }

    /// Such as "1.0 (12)".
    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    #if DEBUG
    private static var macHost: String {
        #if !targetEnvironment(simulator)
        if let name = Bundle.main.object(forInfoDictionaryKey: "LDMacHost") as? String, !name.isEmpty { return name }
        #endif
        return "localhost"
    }
    #endif

    static var websiteURL: URL {
        #if DEBUG
        URL(string: "http://\(macHost):8082")!
        #else
        URL(string: "https://lensdm.com")!
        #endif
    }

    /// The account, posts, people and chats are real. Everything else still shows sample data.
    static func services() -> AppServices {
        var services = AppServices.mock
        if !usesMock {
            let api = APIClient(baseURL: apiURL)
            #if DEBUG
            // For tests: start without the last session.
            if UserDefaults.standard.bool(forKey: "ldSignedOut") {
                api.forgetToken()
                UserDefaults.standard.removeObject(forKey: AppModel.systemsKey)
            }
            // For tests: use the same server when iOS starts the app itself.
            if UserDefaults.standard.bool(forKey: "ldKeepAPI") { UserDefaults.standard.set(apiURL.absoluteString, forKey: "ldAPI") }
            #endif
            services.account = LiveAccountService(api: api)
            services.social = LiveSocialService(api: api)
            services.chat = LiveChatService(api: api)
            services.plan = LivePlanService(api: api)
            services.notifier = Notifier(api: api)
        }
        return services
    }
}
