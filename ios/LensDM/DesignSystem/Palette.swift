import SwiftUI

/// Colour roles for one appearance (light or dark).
///
/// Screens only ever ask for a role, such as `theme.colors.pri`, never a hex
/// value. The names match the CSS variables in the Claude Design prototype
/// (`--bg`, `--card`, `--pri`, …) so the two stay easy to compare.
struct Palette: Sendable {
    /// Screen background.
    var bg: Color
    /// Cards, sheets and text fields.
    var card: Color
    /// Raised fills: selected segments, chat bubbles, icon tiles.
    var pop: Color
    /// Hairlines and input borders.
    var bd: Color
    /// Dashed borders on empty upload targets.
    var bdStrong: Color
    /// Main text and icons.
    var fg: Color
    /// Secondary text.
    var mut: Color
    /// Brand colour: primary buttons, links, active states.
    var pri: Color
    /// Text and icons on top of `pri`.
    var pfg: Color
    /// Soft brand tint behind selected choices (pill cards).
    var priContainer: Color
    /// Text on `priContainer`.
    var onPriContainer: Color
    /// Soft gold tint behind horoscope icons.
    var goldContainer: Color
    /// Text on `goldContainer`.
    var onGoldContainer: Color
    /// Success: verified badges, "Match".
    var ok: Color
    /// Background behind success messages.
    var okbg: Color
    /// Gold accents: featured ring, horoscope facts, warnings.
    var gold: Color
    /// Errors and destructive actions.
    var err: Color
    /// iOS "tertiary fill": unselected chips, segmented tracks, disabled
    /// buttons, the clear button in text fields.
    var fill: Color = Color(.sRGB, red: 118 / 255, green: 118 / 255, blue: 128 / 255, opacity: 0.18)
    /// Gold or orange text on light backgrounds (gold itself is too pale for text).
    var goldText: Color? = nil
    /// Incoming chat bubble.
    var bubble: Color? = nil

    var goldForText: Color { goldText ?? gold }
    var bubbleIn: Color { bubble ?? pop }
}

/// Colours drawn on top of photos and videos. The feed and camera stay dark in
/// both appearances, so these do not change between light and dark.
struct MediaPalette: Sendable {
    /// Backdrop behind media while it loads.
    var base: Color
    /// Text and icons over media.
    var fg: Color
    /// Secondary text over media.
    var fgMuted: Color
    /// Match chip, follow button, like burst, record button.
    var accent: Color
    /// Text on `accent`.
    var onAccent: Color
    /// Floating panels over media: reaction picker, sound disc.
    var panel: Color
    /// Border of floating panels.
    var panelBorder: Color
    /// Selected item inside a floating panel.
    var panelSelected: Color
    /// Verified badge text and background.
    var verified: Color
    var verifiedBg: Color
    /// Featured outline and avatar ring.
    var gold: Color
    /// Report action, recording dot.
    var danger: Color
}

/// A complete, switchable colour scheme: a light palette, a dark palette and
/// the colours used over media.
///
/// To try a different look, copy `Palettes/IOSSystem.swift`, change the
/// values, and add the new set to `PaletteSet.all`. It then appears in
/// Me › Settings › Appearance. Fonts are not part of a palette: the app always
/// uses the system font (SF Pro).
struct PaletteSet: Identifiable, Sendable {
    let id: String
    let name: String
    var light: Palette
    var dark: Palette
    var media: MediaPalette
    /// Fallback avatar backgrounds for people without a photo.
    var avatarTints: [Color]

    func palette(for scheme: ColorScheme) -> Palette {
        scheme == .dark ? dark : light
    }

    static let all: [PaletteSet] = [.iosSystem, .warmHeritage, .monsoon]

    static func named(_ id: String) -> PaletteSet {
        all.first { $0.id == id } ?? .iosSystem
    }
}

extension Color {
    /// `Color(hex: 0x8B1E3F)`. Used only inside palette files.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
