import SwiftUI

/// "Warm Heritage", the palette from design_system.md and the Claude Design
/// prototype. Maroon and gold on warm ivory (light) or espresso (dark).
extension PaletteSet {
    static let warmHeritage = PaletteSet(
        id: "warm-heritage",
        name: "Warm Heritage",
        light: Palette(
            bg: Color(hex: 0xFAF7F2),
            card: Color(hex: 0xFFFFFF),
            pop: Color(hex: 0xF3EDE4),
            bd: Color(hex: 0xE6DFD5),
            bdStrong: Color(hex: 0xC9BFB2),
            fg: Color(hex: 0x1F1D1B),
            mut: Color(hex: 0x5C554E),
            pri: Color(hex: 0x8B1E3F),
            pfg: Color(hex: 0xFFFFFF),
            priContainer: Color(hex: 0xFFECEE),
            onPriContainer: Color(hex: 0x3F0016),
            goldContainer: Color(hex: 0xFFEED8),
            onGoldContainer: Color(hex: 0x422D00),
            ok: Color(hex: 0x1E7E48),
            okbg: Color(hex: 0xE8F5EE),
            gold: Color(hex: 0xC59B27),
            err: Color(hex: 0xC92A2A)
        ),
        dark: Palette(
            bg: Color(hex: 0x141110),
            card: Color(hex: 0x1F1A18),
            pop: Color(hex: 0x2A2320),
            bd: Color(hex: 0x362E2A),
            bdStrong: Color(hex: 0x5A4E48),
            fg: Color(hex: 0xF5F0EB),
            mut: Color(hex: 0xA89F96),
            pri: Color(hex: 0xD95B7A),
            pfg: Color(hex: 0x141110),
            priContainer: Color(hex: 0x45202C),
            onPriContainer: Color(hex: 0xF5F0EB),
            goldContainer: Color(hex: 0x3A3018),
            onGoldContainer: Color(hex: 0xF0DCA8),
            ok: Color(hex: 0x4ADE80),
            okbg: Color(hex: 0x132E1E),
            gold: Color(hex: 0xE0B84C),
            err: Color(hex: 0xF87171)
        ),
        media: MediaPalette(
            base: Color(hex: 0x141110),
            fg: Color(hex: 0xF5F0EB),
            fgMuted: Color(hex: 0xF5F0EB, opacity: 0.7),
            accent: Color(hex: 0xD95B7A),
            onAccent: Color(hex: 0x141110),
            panel: Color(hex: 0x2A2320),
            panelBorder: Color(hex: 0x362E2A),
            panelSelected: Color(hex: 0x45202C),
            verified: Color(hex: 0x4ADE80),
            verifiedBg: Color(hex: 0x132E1E),
            gold: Color(hex: 0xE0B84C),
            danger: Color(hex: 0xF87171)
        ),
        avatarTints: [
            Color(hex: 0x45202C), Color(hex: 0x3A3018), Color(hex: 0x2A2320),
            Color(hex: 0x3A1621), Color(hex: 0x1F2A24),
        ]
    )
}
