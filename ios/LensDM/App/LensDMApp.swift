import SwiftUI

@main
struct LensDMApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app: AppModel
    @State private var themeStore = ThemeStore()

    init() {
        FontRegistry.registerBundledFonts()
        let jump = DebugJump.fromLaunchArguments()
        let model = AppModel(services: AppConfig.services(), startInApp: jump?.startsInApp ?? false)
        jump?.apply(to: model)
        _app = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(themeStore)
        }
    }
}
