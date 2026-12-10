import SwiftUI

/// An example second palette (deep teal and saffron) to show that the whole
/// app re-colours from one file. Pick it in Me › Settings › Appearance.
/// Delete it, or replace the values, once you settle on your own.
extension PaletteSet {
    static let monsoon = PaletteSet(
        id: "monsoon",
        name: "Monsoon (example)",
        light: Palette(
            bg: Color(hex: 0xF4F7F6),
            card: Color(hex: 0xFFFFFF),
            pop: Color(hex: 0xE4ECEA),
            bd: Color(hex: 0xD3DEDB),
            bdStrong: Color(hex: 0xA9BCB7),
            fg: Color(hex: 0x14201E),
            mut: Color(hex: 0x4E5F5B),
            pri: Color(hex: 0x0F5F5A),
            pfg: Color(hex: 0xFFFFFF),
            priContainer: Color(hex: 0xE0F2EF),
            onPriContainer: Color(hex: 0x0B3B37),
            goldContainer: Color(hex: 0xFDF0DC),
            onGoldContainer: Color(hex: 0x3F2A00),
            ok: Color(hex: 0x1E7E48),
            okbg: Color(hex: 0xE5F4EC),
            gold: Color(hex: 0xC27A12),
            err: Color(hex: 0xC92A2A)
        ),
        dark: Palette(
            bg: Color(hex: 0x0E1514),
            card: Color(hex: 0x16201F),
            pop: Color(hex: 0x1F2C2A),
            bd: Color(hex: 0x2B3A37),
            bdStrong: Color(hex: 0x465955),
            fg: Color(hex: 0xEEF4F2),
            mut: Color(hex: 0x95A6A2),
            pri: Color(hex: 0x3CC2B4),
            pfg: Color(hex: 0x0E1514),
            priContainer: Color(hex: 0x17423E),
            onPriContainer: Color(hex: 0xEEF4F2),
            goldContainer: Color(hex: 0x3A2E14),
            onGoldContainer: Color(hex: 0xF5E2BC),
            ok: Color(hex: 0x4ADE80),
            okbg: Color(hex: 0x12291D),
            gold: Color(hex: 0xF0A93B),
            err: Color(hex: 0xF87171)
        ),
        media: MediaPalette(
            base: Color(hex: 0x0E1514),
            fg: Color(hex: 0xEEF4F2),
            fgMuted: Color(hex: 0xEEF4F2, opacity: 0.7),
            accent: Color(hex: 0x3CC2B4),
            onAccent: Color(hex: 0x0E1514),
            panel: Color(hex: 0x1F2C2A),
            panelBorder: Color(hex: 0x2B3A37),
            panelSelected: Color(hex: 0x17423E),
            verified: Color(hex: 0x4ADE80),
            verifiedBg: Color(hex: 0x12291D),
            gold: Color(hex: 0xF0A93B),
            danger: Color(hex: 0xF87171)
        ),
        avatarTints: [
            Color(hex: 0x17423E), Color(hex: 0x3A3018), Color(hex: 0x1F2C2A),
            Color(hex: 0x2A2440), Color(hex: 0x1F2A24),
        ]
    )
}
