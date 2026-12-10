import SwiftUI

/// "iOS System", the default palette (Claude Design "Tala App", Dec 2026):
/// Apple's own system colours, so the app feels native. Pure black in dark,
/// grouped grey in light, system blue for actions.
extension PaletteSet {
    static let iosSystem = PaletteSet(
        id: "ios-system",
        name: "iOS System",
        light: Palette(
            bg: Color(hex: 0xF2F2F7),
            card: Color(hex: 0xFFFFFF),
            pop: Color(hex: 0xE5E5EA),
            bd: Color(hex: 0xC6C6C8),
            bdStrong: Color(hex: 0xAEAEB2),
            fg: Color(hex: 0x000000),
            mut: Color(hex: 0x6C6C70),
            pri: Color(hex: 0x007AFF),
            pfg: Color(hex: 0xFFFFFF),
            priContainer: Color(hex: 0xE5F1FF),
            onPriContainer: Color(hex: 0x0040DD),
            goldContainer: Color(hex: 0xFFF2DE),
            onGoldContainer: Color(hex: 0xA05A00),
            ok: Color(hex: 0x34C759),
            okbg: Color(hex: 0xE3F9E9),
            gold: Color(hex: 0xFF9500),
            err: Color(hex: 0xFF3B30),
            fill: Color(hex: 0x767680, opacity: 0.12),
            goldText: Color(hex: 0xC76A00),
            bubble: Color(hex: 0xE9E9EB)
        ),
        dark: Palette(
            bg: Color(hex: 0x000000),
            card: Color(hex: 0x1C1C1E),
            pop: Color(hex: 0x2C2C2E),
            bd: Color(hex: 0x38383A),
            bdStrong: Color(hex: 0x545458),
            fg: Color(hex: 0xFFFFFF),
            mut: Color(hex: 0x98989F),
            pri: Color(hex: 0x0A84FF),
            pfg: Color(hex: 0xFFFFFF),
            priContainer: Color(hex: 0x0A2A4D),
            onPriContainer: Color(hex: 0x64B5FF),
            goldContainer: Color(hex: 0x3A2808),
            onGoldContainer: Color(hex: 0xFFC266),
            ok: Color(hex: 0x30D158),
            okbg: Color(hex: 0x0F2E18),
            gold: Color(hex: 0xFF9F0A),
            err: Color(hex: 0xFF453A),
            fill: Color(hex: 0x767680, opacity: 0.24),
            goldText: Color(hex: 0xFF9F0A),
            bubble: Color(hex: 0x262628)
        ),
        media: MediaPalette(
            base: Color(hex: 0x000000),
            fg: Color(hex: 0xFFFFFF),
            fgMuted: Color(hex: 0xFFFFFF, opacity: 0.7),
            accent: Color(hex: 0x0A84FF),
            onAccent: Color(hex: 0xFFFFFF),
            panel: Color(hex: 0x2C2C2E),
            panelBorder: Color(hex: 0x38383A),
            panelSelected: Color(hex: 0x0A2A4D),
            verified: Color(hex: 0x30D158),
            verifiedBg: Color(hex: 0x0F2E18),
            gold: Color(hex: 0xFF9F0A),
            danger: Color(hex: 0xFF453A)
        ),
        avatarTints: [
            Color(hex: 0x45202C), Color(hex: 0x2A3F3A), Color(hex: 0x1F3A4D),
            Color(hex: 0x3A3018), Color(hex: 0x33264D),
        ]
    )
}
