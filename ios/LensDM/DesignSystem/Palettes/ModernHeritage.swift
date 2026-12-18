import SwiftUI

/// "Modern Heritage", the app's colour system: deep crimson-maroon and
/// antique gold on warm alabaster (light) or warm charcoal (dark). Values are
/// the design tokens from the colour system document; each role in
/// `Palette` names the token it uses.
extension PaletteSet {
    static let modernHeritage = PaletteSet(
        id: "modern-heritage",
        name: "Modern Heritage",
        light: Palette(
            bg: Color(hex: 0xFAF8F5),             // --bg-canvas
            card: Color(hex: 0xFFFFFF),           // --bg-surface
            pop: Color(hex: 0xF3EFEA),            // --bg-subtle
            bd: Color(hex: 0xE8E2DC),             // --border-default
            bdStrong: Color(hex: 0x8F8588),       // --text-muted
            fg: Color(hex: 0x1F1A1C),             // --text-primary
            mut: Color(hex: 0x63595C),            // --text-secondary
            faint: Color(hex: 0x8F8588),          // --text-muted
            pri: Color(hex: 0x8E1B3A),            // --brand-primary
            priPressed: Color(hex: 0x70132C),     // --brand-hover
            pfg: Color(hex: 0xFFFFFF),            // --brand-foreground
            priContainer: Color(hex: 0xFDF2F5),   // --brand-tint
            onPriContainer: Color(hex: 0x8E1B3A), // --brand-primary
            goldContainer: Color(hex: 0xFBF7EB),  // --accent-tint
            onGoldContainer: Color(hex: 0x1F1A1C),// --accent-foreground (gold is not for small text on light)
            gold: Color(hex: 0xC59B27),           // --accent-gold
            onGold: Color(hex: 0x1F1A1C),         // --accent-foreground
            ok: Color(hex: 0x1B6B4A),             // --status-verified
            okbg: Color(hex: 0xEBF5F0),           // --status-verified-bg
            warn: Color(hex: 0xB45309),           // --status-warning
            warnbg: Color(hex: 0xFEF3C7),         // --status-warning-bg
            err: Color(hex: 0x991B1B),            // --status-danger
            errbg: Color(hex: 0xFEE2E2),          // --status-danger-bg
            online: Color(hex: 0x16A34A),         // --status-online
            fill: Color(hex: 0xF3EFEA),           // --bg-subtle
            goldText: Color(hex: 0xB45309),       // --status-warning: gold-family and readable
            bubbleIn: Color(hex: 0xF3EFEA)        // --bg-subtle
        ),
        dark: Palette(
            bg: Color(hex: 0x121011),
            card: Color(hex: 0x1C191A),
            pop: Color(hex: 0x262223),
            bd: Color(hex: 0x2E292B),
            bdStrong: Color(hex: 0x756D70),
            fg: Color(hex: 0xF5F0F2),
            mut: Color(hex: 0xA89FA2),
            faint: Color(hex: 0x756D70),
            pri: Color(hex: 0xE05275),
            priPressed: Color(hex: 0xEB7391),
            pfg: Color(hex: 0x121011),
            priContainer: Color(hex: 0x331820),
            onPriContainer: Color(hex: 0xE05275),
            goldContainer: Color(hex: 0x2E2614),
            onGoldContainer: Color(hex: 0xE2B94B),
            gold: Color(hex: 0xE2B94B),
            onGold: Color(hex: 0x121011),
            ok: Color(hex: 0x34A877),
            okbg: Color(hex: 0x132B21),
            warn: Color(hex: 0xF59E0B),
            warnbg: Color(hex: 0x2E2010),
            err: Color(hex: 0xF87171),
            errbg: Color(hex: 0x301515),
            online: Color(hex: 0x22C55E),
            fill: Color(hex: 0x262223),
            goldText: Color(hex: 0xE2B94B),
            bubbleIn: Color(hex: 0x262223)
        ),
        // The feed, blind date and camera are always dark: the dark tokens,
        // with the rose brand colour as the accent.
        media: MediaPalette(
            base: Color(hex: 0x121011),
            fg: Color(hex: 0xF5F0F2),
            fgMuted: Color(hex: 0xF5F0F2, opacity: 0.7),
            accent: Color(hex: 0xE05275),
            onAccent: Color(hex: 0x121011),
            panel: Color(hex: 0x262223),
            panelBorder: Color(hex: 0x2E292B),
            panelSelected: Color(hex: 0x331820),
            verified: Color(hex: 0x34A877),
            verifiedBg: Color(hex: 0x132B21),
            gold: Color(hex: 0xE2B94B),
            danger: Color(hex: 0xF87171)
        ),
        // Initials avatars: brand, verified, warning and secondary-text
        // shades from the light tokens, all readable with white initials.
        avatarTints: [
            Color(hex: 0x8E1B3A), Color(hex: 0x1B6B4A), Color(hex: 0x70132C),
            Color(hex: 0xB45309), Color(hex: 0x63595C),
        ]
    )
}
