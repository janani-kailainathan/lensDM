import SwiftUI
import UIKit

// The type system from design_system.md §3 ("Typography & Hierarchy"),
// mobile sizes. To change a typeface, add its .ttf files to Resources/Fonts
// and change the PostScript names in `FontFace`.

/// Bundled font files, by PostScript name.
enum FontFace {
    enum Weight: Sendable { case regular, medium, semibold, bold }

    enum Family: Sendable {
        /// Playfair Display: brand moments and people's names.
        case serif
        /// Plus Jakarta Sans: headings, interface and body copy.
        case sans
        /// Menlo: labels on placeholder media only.
        case mono
    }

    static func name(_ family: Family, _ weight: Weight) -> String {
        switch family {
        case .serif:
            switch weight {
            case .bold: "PlayfairDisplay-Bold"
            default: "PlayfairDisplay-SemiBold"
            }
        case .sans:
            switch weight {
            case .regular: "PlusJakartaSans-Regular"
            case .medium: "PlusJakartaSans-Medium"
            case .semibold: "PlusJakartaSans-SemiBold"
            case .bold: "PlusJakartaSans-Bold"
            }
        case .mono: "Menlo-Regular"
        }
    }

    /// Local-script fallbacks (design_system.md: Noto Sinhala / Tamil). Any
    /// Sinhala or Tamil characters in a string use these at a matching weight:
    /// Noto Serif inside serif headings, Noto Sans everywhere else, so a name
    /// written in Sinhala matches the style of the heading around it.
    static func scriptFallbacks(_ family: Family, _ weight: Weight) -> [String] {
        if family == .serif {
            return weight == .bold
                ? ["NotoSerifSinhala-Bold", "NotoSerifTamil-Bold"]
                : ["NotoSerifSinhala-SemiBold", "NotoSerifTamil-SemiBold"]
        }
        switch weight {
        case .regular: return ["NotoSansSinhala-Regular", "NotoSansTamil-Regular"]
        case .medium: return ["NotoSansSinhala-Medium", "NotoSansTamil-Medium"]
        case .semibold, .bold: return ["NotoSansSinhala-SemiBold", "NotoSansTamil-SemiBold"]
        }
    }
}

/// One named text style.
struct TextStyle: Sendable {
    var family: FontFace.Family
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

    /// Body styles get the taller Sinhala/Tamil line height.
    var isBodyText: Bool { lineHeight >= 1.45 && family != .mono }

    /// The font at a given Dynamic Type size, with Sinhala and Tamil fallbacks.
    func uiFont(_ dynamicType: DynamicTypeSize = .large) -> UIFont {
        let fallbacks = FontFace.scriptFallbacks(family, weight).map { UIFontDescriptor(name: $0, size: size) }
        var attributes: [UIFontDescriptor.AttributeName: Any] = [
            .name: FontFace.name(family, weight),
            .cascadeList: fallbacks,
        ]
        if family == .serif {
            // Playfair defaults to old-style figures (3, 4, 5, 7, 9 drop below
            // the line). Use full-height lining figures instead.
            attributes[.featureSettings] = [[
                UIFontDescriptor.FeatureKey.type: kNumberCaseType,
                UIFontDescriptor.FeatureKey.selector: kUpperCaseNumbersSelector,
            ]]
        }
        let descriptor = UIFontDescriptor(fontAttributes: attributes)
        let base = UIFont(descriptor: descriptor, size: size)
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicType))
        return UIFontMetrics(forTextStyle: relativeTo.uiTextStyle).scaledFont(for: base, compatibleWith: traits)
    }

    func font(_ dynamicType: DynamicTypeSize = .large) -> Font { Font(uiFont(dynamicType)) }
}

/// The app's type scale.
struct Typography: Sendable {
    // design_system.md roles (mobile sizes)

    // Serif: brand moments only (Playfair Display).

    /// Landing hero, assistant greeting. 32 Bold, 1.20, −0.02em.
    var display = TextStyle(family: .serif, weight: .bold, size: 32, lineHeight: 1.2, tracking: -0.02, relativeTo: .largeTitle)
    /// People's names on profiles. 26 SemiBold, 1.25, −0.01em.
    var name = TextStyle(family: .serif, weight: .semibold, size: 26, lineHeight: 1.25, tracking: -0.01, relativeTo: .title)
    /// The match result ("Strong match"). 20 SemiBold, 1.30.
    var verdict = TextStyle(family: .serif, weight: .semibold, size: 20, lineHeight: 1.3, relativeTo: .title3)

    // Sans headings (Plus Jakarta Sans), as in Instagram, TikTok and Claude:
    // navigation and section titles share the interface font.

    /// Screen titles ("Activity", "Let's DM", onboarding steps). 26 Bold, 1.25, −0.01em.
    var h1 = TextStyle(family: .sans, weight: .bold, size: 26, lineHeight: 1.25, tracking: -0.01, relativeTo: .title)
    /// Section and sheet titles ("Trending sounds", "Share"). 20 Bold, 1.30, −0.005em.
    var h2 = TextStyle(family: .sans, weight: .bold, size: 20, lineHeight: 1.3, tracking: -0.005, relativeTo: .title3)
    /// Card titles, handles, screen titles in bars. 17 SemiBold, 1.40.
    var h3 = TextStyle(family: .sans, weight: .semibold, size: 17, lineHeight: 1.4, relativeTo: .headline)
    /// Bios and "About me". 16 Regular, 1.65.
    var bodyLarge = TextStyle(family: .sans, weight: .regular, size: 16, lineHeight: 1.65, relativeTo: .body)
    /// Standard text and biodata values. 16 Regular, 1.55.
    var body = TextStyle(family: .sans, weight: .regular, size: 16, lineHeight: 1.55, relativeTo: .body)
    /// Body text with emphasis: list names, button labels.
    var bodyMedium = TextStyle(family: .sans, weight: .medium, size: 16, lineHeight: 1.55, relativeTo: .body)
    var bodyStrong = TextStyle(family: .sans, weight: .semibold, size: 16, lineHeight: 1.55, relativeTo: .body)
    /// Field labels and short metadata (times, handles, counts). 14 Medium, 1.45, 0.01em.
    var label = TextStyle(family: .sans, weight: .medium, size: 14, lineHeight: 1.45, tracking: 0.01, relativeTo: .subheadline)
    var labelStrong = TextStyle(family: .sans, weight: .semibold, size: 14, lineHeight: 1.45, tracking: 0.01, relativeTo: .subheadline)
    /// Verification and match tags. 12 SemiBold, uppercase, 0.04em.
    var badge = TextStyle(family: .sans, weight: .semibold, size: 12, lineHeight: 1.2, tracking: 0.04, uppercase: true, relativeTo: .caption)

    // Below the 16pt floor on purpose: captions under icons and counts drawn
    // over thumbnails (tab bar, share options, grid view counts).

    var caption = TextStyle(family: .sans, weight: .medium, size: 12, lineHeight: 1.2, relativeTo: .caption)

    // Special purpose

    /// Feed tabs over video (Following / For You / Discover).
    var feedTab = TextStyle(family: .sans, weight: .medium, size: 17, lineHeight: 1.2, relativeTo: .headline)
    /// The selected feed tab, a step bolder.
    var feedTabSelected = TextStyle(family: .sans, weight: .semibold, size: 17, lineHeight: 1.2, relativeTo: .headline)
    /// Initials in avatars, sized to the circle (see `Avatar`).
    func initials(size: CGFloat) -> TextStyle {
        TextStyle(family: .sans, weight: .semibold, size: size, lineHeight: 1.0, relativeTo: .body)
    }
    /// Profile stats ("214K Followers").
    var stat = TextStyle(family: .sans, weight: .semibold, size: 16, lineHeight: 1.3, relativeTo: .body)
    /// Overall match percentage.
    var bigStat = TextStyle(family: .sans, weight: .semibold, size: 24, lineHeight: 1.1, relativeTo: .title2)
    /// Scrub time while holding a video.
    var clock = TextStyle(family: .sans, weight: .medium, size: 20, lineHeight: 1.1, relativeTo: .title3)
    /// Life path numbers on the match sheet.
    var bigNumber = TextStyle(family: .serif, weight: .semibold, size: 40, lineHeight: 1.0, relativeTo: .largeTitle)
    /// Chart facts (Nakath, Rashi, Life path values).
    var fact = TextStyle(family: .serif, weight: .semibold, size: 18, lineHeight: 1.2, relativeTo: .headline)
    /// Labels on placeholder media.
    var mono = TextStyle(family: .mono, weight: .regular, size: 12, lineHeight: 1.3, tracking: 0.04, relativeTo: .caption)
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
        let multiple = style.isBodyText && script != .english ? max(style.lineHeight, 1.75) : style.lineHeight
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
