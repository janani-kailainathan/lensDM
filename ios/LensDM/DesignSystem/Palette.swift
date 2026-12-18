import SwiftUI

/// Colour roles for one appearance (light or dark).
///
/// Screens only ever ask for a role, such as `theme.colors.pri`, never a hex
/// value. Each role notes the token it comes from in the "Modern Heritage"
/// colour system (`--bg-canvas`, `--brand-primary`, …).
struct Palette: Sendable {
    /// Screen background. `--bg-canvas`
    var bg: Color
    /// Cards, sheets and text fields. `--bg-surface`
    var card: Color
    /// Raised fills: selected segments, chat bubbles. `--bg-subtle`
    var pop: Color
    /// Hairlines and input borders. `--border-default`
    var bd: Color
    /// Dashed borders on empty upload targets. `--text-muted`
    var bdStrong: Color
    /// Main text and icons. `--text-primary`
    var fg: Color
    /// Secondary text: metadata, labels. `--text-secondary`
    var mut: Color
    /// Placeholders, timestamps, disabled labels. `--text-muted`
    var faint: Color
    /// Brand colour: primary buttons, links, active states. `--brand-primary`
    var pri: Color
    /// Pressed primary buttons. `--brand-hover`
    var priPressed: Color
    /// Text and icons on top of `pri`. `--brand-foreground`
    var pfg: Color
    /// Soft brand tint behind selected choices. `--brand-tint`
    var priContainer: Color
    /// Text on `priContainer`.
    var onPriContainer: Color
    /// Soft gold tint behind horoscope and premium items. `--accent-tint`
    var goldContainer: Color
    /// Text on `goldContainer`.
    var onGoldContainer: Color
    /// Gold accents: featured ring, stars, premium badges. `--accent-gold`
    var gold: Color
    /// Text and icons on top of `gold`. `--accent-foreground`
    var onGold: Color
    /// Verified and high-match. `--status-verified`
    var ok: Color
    /// Behind verified and high-match tags. `--status-verified-bg`
    var okbg: Color
    /// Moderate match, pending review. `--status-warning`
    var warn: Color
    /// Behind moderate-match alerts. `--status-warning-bg`
    var warnbg: Color
    /// Errors, incompatibilities and destructive actions. `--status-danger`
    var err: Color
    /// Behind validation errors and critical warnings. `--status-danger-bg`
    var errbg: Color
    /// Online dot on avatars. `--status-online`
    var online: Color
    /// Unselected chips, segmented tracks, disabled buttons. `--bg-subtle`
    var fill: Color
    /// Gold-family text that stays readable on light backgrounds (gold
    /// itself is for borders, icons and badges, not small text).
    var goldText: Color
    /// Incoming chat bubble.
    var bubbleIn: Color

    var goldForText: Color { goldText }

    /// A tone's fill, for icon tiles, chips and dots.
    func tone(_ t: Tone) -> Color {
        switch t {
        case .brand: pri
        case .gold: gold
        case .verified: ok
        case .warning: warn
        case .danger: err
        case .neutral: mut
        }
    }

    /// Text or icons on top of a tone's fill.
    func onTone(_ t: Tone) -> Color { t == .gold ? onGold : pfg }
}

/// The colour families from the palette that coloured items (settings
/// tiles, chart systems, ratings, nakath times) are drawn in.
enum Tone: Sendable, Hashable {
    case brand, gold, verified, warning, danger, neutral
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

/// The app's colour scheme: a light palette, a dark palette and the colours
/// used over media. There is one, "Modern Heritage"
/// (`Palettes/ModernHeritage.swift`); people choose only light, dark or
/// automatic. Fonts are not part of a palette: the app always uses the
/// system font (SF Pro).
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

    /// The app's only palette.
    static let current: PaletteSet = .modernHeritage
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
