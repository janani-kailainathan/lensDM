import SwiftUI
import Observation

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

    static let `default` = Theme(palette: .warmHeritage, scheme: .dark)
}

extension EnvironmentValues {
    @Entry var theme: Theme = .default
}

/// The app's chosen palette and appearance. Saved between launches.
@Observable
final class ThemeStore {
    enum Appearance: String, CaseIterable, Identifiable {
        case dark, light
        var id: String { rawValue }
        var scheme: ColorScheme { self == .dark ? .dark : .light }
        var label: String { self == .dark ? "Dark" : "Light" }
    }

    var paletteID: String {
        didSet { UserDefaults.standard.set(paletteID, forKey: Keys.palette) }
    }
    var appearance: Appearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    init() {
        let defaults = UserDefaults.standard
        paletteID = defaults.string(forKey: Keys.palette) ?? PaletteSet.warmHeritage.id
        appearance = Appearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .dark
    }

    var paletteSet: PaletteSet { .named(paletteID) }

    /// The theme for the app's chosen appearance.
    var theme: Theme { Theme(palette: paletteSet, scheme: appearance.scheme) }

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
}
