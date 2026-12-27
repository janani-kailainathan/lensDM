import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            switch app.phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(themeStore.theme.colors.bg.ignoresSafeArea())
                    .themed(themeStore.theme)
            case let .problem(text):
                StartProblemView(text: text)
                    .themed(themeStore.theme)
            case .onboarding:
                OnboardingFlow()
                    .themed(themeStore.theme(.dark))
                    .transition(.opacity)
            case .plan:
                PlanView(required: true)
                    .themed(themeStore.theme)
                    .transition(.opacity)
            case .app:
                MainView()
                    .themed(themeStore.theme)
                    .transition(.opacity)
            }
        }
        .toastHost()
        // Text grows with the user's setting up to the second accessibility
        // size; compact chrome sets lower ceilings of its own.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .overlay {
            if let celebration = app.celebration {
                CelebrationView(name: celebration.name) {
                    withAnimation(.easeOut(duration: 0.25)) { app.celebration = nil }
                }
                .themed(themeStore.theme)
                .transition(.opacity)
            }
        }
        .preferredColorScheme(statusBarScheme)
        .task { await app.start() }
        .onOpenURL { if let link = SharedLink($0) { app.link = link } }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Task { await app.refreshVerification() } }
            if phase == .active { Task { await app.checkPlan() } }
            if phase == .active { Task { await app.notifier?.refresh() } }
            if phase == .active { themeStore.systemScheme = ThemeStore.currentSystemScheme() }
        }
    }

    /// The feed and camera are always dark, so the status bar stays light
    /// over them even in the light appearance.
    private var statusBarScheme: ColorScheme {
        if app.phase == .onboarding { return .dark }
        if app.mediaOnScreen || app.coverUnderStatusBar { return .dark }
        return themeStore.scheme
    }
}

/// Shown when the app can't find out who is signed in.
private struct StartProblemView: View {
    let text: String
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        ContentUnavailableView {
            Label("Can't open LensDM", systemImage: "wifi.exclamationmark")
        } description: {
            Text(text)
        } actions: {
            Button("Try again") { Task { await app.start() } }
                .buttonStyle(.ld(.primary, fullWidth: false))
            Button("Sign out") { Task { await app.signOut() } }
                .buttonStyle(.ld(.link, size: .compact, fullWidth: false))
        }
        .background(theme.colors.bg.ignoresSafeArea())
        .tint(theme.colors.pri)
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
            .environment(\.locale, Language.locale)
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
