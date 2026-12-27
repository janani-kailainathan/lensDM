import SwiftUI
import Observation
import UIKit

/// Everything a screen needs to draw itself. Read it with
/// `@Environment(\.theme) private var theme`.
struct Theme: Sendable {
    var colors: Palette
    var media: MediaPalette
    var avatarTints: [Color]
    var type = Typography()
    var metrics = Metrics()
    var scheme: ColorScheme

    init(palette: PaletteSet, scheme: ColorScheme) {
        colors = palette.palette(for: scheme)
        media = palette.media
        avatarTints = palette.avatarTints
        self.scheme = scheme
    }

    func avatarTint(_ index: Int) -> Color {
        avatarTints[abs(index) % max(avatarTints.count, 1)]
    }

    static let `default` = Theme(palette: .current, scheme: .dark)
}

extension EnvironmentValues {
    @Entry var theme: Theme = .default
}

/// The app's chosen appearance (light, dark or automatic). Saved between
/// launches. The palette itself is fixed: `PaletteSet.current`.
@Observable
final class ThemeStore {
    enum Appearance: String, CaseIterable, Identifiable {
        /// Follows the phone's light/dark setting.
        case system, dark, light
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: tr("Automatic")
            case .dark: tr("Dark")
            case .light: tr("Light")
            }
        }
    }

    var appearance: Appearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    init() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.palette)  // from when palettes were selectable
        appearance = Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
    }

    /// The phone's own light/dark setting. Kept up to date by RootView.
    var systemScheme: ColorScheme = ThemeStore.currentSystemScheme()

    /// The scheme the app draws in: the user's choice, or the phone's.
    var scheme: ColorScheme {
        switch appearance {
        case .system: systemScheme
        case .dark: .dark
        case .light: .light
        }
    }

    /// Reads the device setting, which the app's own light/dark override
    /// (used to keep the status bar readable over video) doesn't change.
    static func currentSystemScheme() -> ColorScheme {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let style = scene?.screen.traitCollection.userInterfaceStyle ?? UITraitCollection.current.userInterfaceStyle
        return style == .dark ? .dark : .light
    }

    var paletteSet: PaletteSet { .current }

    /// The theme for the app's chosen appearance.
    var theme: Theme { Theme(palette: paletteSet, scheme: scheme) }

    /// The theme for a fixed appearance, for screens that are always light
    /// (onboarding, the sound picker) whatever the user chose.
    func theme(_ scheme: ColorScheme) -> Theme { Theme(palette: paletteSet, scheme: scheme) }

    private enum Keys {
        static let palette = "theme.palette"
        static let appearance = "theme.appearance"
    }
}

extension View {
    /// Puts a theme in the environment and matches the system colour scheme
    /// (keyboard, pickers, scroll indicators) to it.
    func themed(_ theme: Theme) -> some View {
        environment(\.theme, theme)
            .environment(\.colorScheme, theme.scheme)
    }

    /// `themed`, for the root of a sheet: also sets the sheet's own light
    /// or dark appearance, so its system glass matches the theme even when
    /// the window behind it is dark (over the feed or a profile cover), and
    /// the brand tint (the feed tints its chrome white).
    func sheetThemed(_ theme: Theme) -> some View {
        themed(theme)
            .tint(theme.colors.pri)
            .preferredColorScheme(theme.scheme)
    }
}
