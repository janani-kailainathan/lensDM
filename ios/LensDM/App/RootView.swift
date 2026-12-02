import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore

    var body: some View {
        ZStack {
            switch app.phase {
            case .onboarding:
                OnboardingFlow()
                    .themed(themeStore.theme(.light))
                    .transition(.opacity)
            case .app:
                MainView()
                    .themed(themeStore.theme)
                    .transition(.opacity)
            }
        }
        .toastHost()
        .preferredColorScheme(statusBarScheme)
        .task { await app.load() }
    }

    /// The feed and camera are always dark, so the status bar stays light
    /// over them even in the light appearance.
    private var statusBarScheme: ColorScheme {
        if app.phase == .onboarding { return .light }
        if app.mediaOnScreen { return .dark }
        return themeStore.appearance.scheme
    }
}

extension View {
    /// Shows the app's toast over this view. Applied at the root and inside
    /// sheets, so a toast is never hidden behind a sheet.
    func toastHost() -> some View { modifier(ToastHost()) }
}

private struct ToastHost: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore

    func body(content: Content) -> some View {
        content
            .environment(\.scriptLanguage, app.language)
            .overlay(alignment: .top) {
            if let message = app.toast {
                ToastView(message: message)
                    .themed(themeStore.theme)
                    .padding(.top, 50)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
    }
}
