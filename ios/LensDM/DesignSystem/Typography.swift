import SwiftUI
import UIKit

// The type system: Apple's system font (SF Pro) on the iOS type ramp, as in
// the Claude Design prototype ("Styled after Apple's iOS defaults"). Fonts are
// fixed on purpose; only colour palettes are swappable.
//
// Sinhala and Tamil characters fall back to the bundled Noto Sans Sinhala /
// Tamil, and body text gets 1.75 line height in those languages so vowel
// signs never clip.

/// Font families the app draws with.
enum FontFace {
    enum Weight: Sendable { case regular, medium, semibold, bold, heavy }

    enum Family: Sendable {
        /// SF Pro: everything.
        case system
        /// SF Pro Rounded: counts and numbers that should feel friendly.
        case rounded
        /// SF Mono: labels on placeholder media only.
        case mono
    }

    /// Local-script fallbacks for Sinhala and Tamil, at a matching weight.
    static func scriptFallbacks(_ weight: Weight) -> [String] {
        switch weight {
        case .regular: ["NotoSansSinhala-Regular", "NotoSansTamil-Regular"]
        case .medium: ["NotoSansSinhala-Medium", "NotoSansTamil-Medium"]
        case .semibold, .bold, .heavy: ["NotoSansSinhala-SemiBold", "NotoSansTamil-SemiBold"]
        }
    }
}

private extension FontFace.Weight {
    var ui: UIFont.Weight {
        switch self {
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }
}

/// One named text style.
struct TextStyle: Sendable {
    var family: FontFace.Family = .system
    var weight: FontFace.Weight
    var size: CGFloat
    /// Line height as a multiple of the font size (CSS `line-height`).
    var lineHeight: CGFloat = 1.2
    /// Letter spacing in em (CSS `letter-spacing`).
    var tracking: CGFloat = 0
    var uppercase = false
    /// Which system text style it scales with when the user changes the
    /// text size (Settings › Display & Text Size).
    var relativeTo: Font.TextStyle = .body
    /// Running text: gets the taller Sinhala/Tamil line height.
    var isBodyText = false

    /// The font at a given Dynamic Type size, with Sinhala and Tamil fallbacks.
    func uiFont(_ dynamicType: DynamicTypeSize = .large) -> UIFont {
        let base: UIFont
        switch family {
        case .mono:
            base = .monospacedSystemFont(ofSize: size, weight: weight.ui)
        case .system, .rounded:
            var descriptor = UIFont.systemFont(ofSize: size, weight: weight.ui).fontDescriptor
            if family == .rounded, let rounded = descriptor.withDesign(.rounded) { descriptor = rounded }
            descriptor = descriptor.addingAttributes([
                .cascadeList: FontFace.scriptFallbacks(weight).map { UIFontDescriptor(name: $0, size: size) },
            ])
            base = UIFont(descriptor: descriptor, size: size)
        }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicType))
        return UIFontMetrics(forTextStyle: relativeTo.uiTextStyle).scaledFont(for: base, compatibleWith: traits)
    }

    func font(_ dynamicType: DynamicTypeSize = .large) -> Font { Font(uiFont(dynamicType)) }
}

/// The app's type scale: the iOS ramp (Large Title 34, Title 28/22/20,
/// Headline 17, Body 17, Callout 16, Subheadline 15, Footnote 13, Caption 12).
struct Typography: Sendable {
    // Brand moments

    /// Landing hero ("Meet your match…"). 34 Bold, 40/34, −0.02em.
    var display = TextStyle(weight: .bold, size: 34, lineHeight: 1.18, tracking: -0.02, relativeTo: .largeTitle)
    /// People's names on profiles. 24 Bold.
    var name = TextStyle(weight: .bold, size: 24, lineHeight: 1.2, tracking: -0.01, relativeTo: .title2)
    /// The match result ("Strong match"). 20 Semibold.
    var verdict = TextStyle(weight: .semibold, size: 20, lineHeight: 1.25, relativeTo: .title3)

    // Headings

    /// Large titles: screen titles and onboarding steps. 34 Bold, 41/34.
    var h1 = TextStyle(weight: .bold, size: 34, lineHeight: 1.2, tracking: 0.01, relativeTo: .largeTitle)
    /// Title 2: section and sheet titles. 22 Bold.
    var h2 = TextStyle(weight: .bold, size: 22, lineHeight: 1.27, relativeTo: .title2)
    /// Headline: card titles, handles, titles in navigation bars. 17 Semibold.
    var h3 = TextStyle(weight: .semibold, size: 17, lineHeight: 1.3, relativeTo: .headline)

    // Body

    /// Bios and "About me". 17 Regular.
    var bodyLarge = TextStyle(weight: .regular, size: 17, lineHeight: 1.35, relativeTo: .body, isBodyText: true)
    /// Standard text, list rows and form values. 17 Regular, 22/17.
    var body = TextStyle(weight: .regular, size: 17, lineHeight: 1.3, relativeTo: .body, isBodyText: true)
    var bodyMedium = TextStyle(weight: .medium, size: 17, lineHeight: 1.3, relativeTo: .body, isBodyText: true)
    var bodyStrong = TextStyle(weight: .semibold, size: 17, lineHeight: 1.3, relativeTo: .body, isBodyText: true)
    /// Callout: secondary buttons, chips. 16 Regular.
    var callout = TextStyle(weight: .regular, size: 16, lineHeight: 1.3, relativeTo: .callout, isBodyText: true)
    /// Subheadline: metadata, captions under rows. 15 Regular, 20/15.
    var label = TextStyle(weight: .regular, size: 15, lineHeight: 1.33, relativeTo: .subheadline)
    var labelStrong = TextStyle(weight: .semibold, size: 15, lineHeight: 1.33, relativeTo: .subheadline)
    /// Footnote: row subtitles, section footers, timestamps. 13 Regular, 18/13.
    var footnote = TextStyle(weight: .regular, size: 13, lineHeight: 1.38, relativeTo: .footnote)
    /// Section headers in grouped lists (uppercase footnote).
    var sectionHeader = TextStyle(weight: .regular, size: 13, lineHeight: 1.38, tracking: 0.02, uppercase: true, relativeTo: .footnote)
    /// Verification and match tags. 12 Semibold, uppercase.
    var badge = TextStyle(weight: .semibold, size: 12, lineHeight: 1.2, tracking: 0.04, uppercase: true, relativeTo: .caption)
    /// Captions under icons and counts drawn over thumbnails. 12 Medium.
    var caption = TextStyle(weight: .medium, size: 12, lineHeight: 1.2, relativeTo: .caption)

    // Special purpose

    /// Feed tabs over video (Blind date / For You).
    var feedTab = TextStyle(weight: .medium, size: 15, lineHeight: 1.2, relativeTo: .subheadline)
    /// The selected feed tab, a step bolder.
    var feedTabSelected = TextStyle(weight: .semibold, size: 15, lineHeight: 1.2, relativeTo: .subheadline)
    /// Initials in avatars, sized to the circle (see `Avatar`).
    func initials(size: CGFloat) -> TextStyle {
        TextStyle(weight: .semibold, size: size, lineHeight: 1.0, relativeTo: .body)
    }
    /// Profile stats ("214K Followers").
    var stat = TextStyle(weight: .semibold, size: 17, lineHeight: 1.2, relativeTo: .headline)
    /// Counts under the feed's side buttons.
    var railCount = TextStyle(weight: .medium, size: 15, lineHeight: 1.0, relativeTo: .subheadline)
    /// Overall match percentage.
    var bigStat = TextStyle(family: .rounded, weight: .bold, size: 28, lineHeight: 1.1, relativeTo: .title)
    /// Scrub time while holding a video.
    var clock = TextStyle(weight: .medium, size: 20, lineHeight: 1.1, relativeTo: .title3)
    /// Life path numbers on the match sheet.
    var bigNumber = TextStyle(family: .rounded, weight: .bold, size: 40, lineHeight: 1.0, relativeTo: .largeTitle)
    /// Chart facts (Nakath, Rashi, Life path values).
    var fact = TextStyle(weight: .semibold, size: 17, lineHeight: 1.2, relativeTo: .headline)
    /// Labels on placeholder media.
    var mono = TextStyle(family: .mono, weight: .medium, size: 12, lineHeight: 1.3, tracking: 0.04, relativeTo: .caption)
}

extension EnvironmentValues {
    /// The language text is written in. Sinhala and Tamil get taller lines
    /// (design_system.md: line-height 1.75) so vowel signs never clip.
    @Entry var scriptLanguage: AppLanguage = .english
}

extension View {
    /// Applies a named text style: `Text("Hi").textStyle(theme.type.h1)`.
    func textStyle(_ style: TextStyle) -> some View {
        modifier(TextStyleModifier(style: style))
    }
}

private struct TextStyleModifier: ViewModifier {
    let style: TextStyle
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scriptLanguage) private var script

    func body(content: Content) -> some View {
        let font = style.uiFont(dynamicType)
        let multiple = style.isBodyText && script.code != "en" ? max(style.lineHeight, 1.75) : style.lineHeight
        let extra = max(0, multiple * font.pointSize - font.lineHeight)
        content
            .font(Font(font))
            .tracking(style.tracking * font.pointSize)
            .lineSpacing(extra)
            .textCase(style.uppercase ? .uppercase : nil)
    }
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}
