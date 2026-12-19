import SwiftUI

/// The app's buttons: stock iOS button styles, sizes and shapes, tinted
/// with the brand red (see "Design rule" in the iOS README). Use as
/// `.buttonStyle(.ld(.primary))`.
struct LDButtonStyle: PrimitiveButtonStyle {
    enum Kind {
        /// The main action: `.glassProminent`, filled with the tint.
        case primary
        /// A second action: `.bordered`. (Glass buttons barely show on
        /// glass sheets, so bordered is used everywhere for consistency.)
        case secondary
        /// Same as `secondary`.
        case tonal
        /// Text only, in the tint: `.borderless`.
        case link
        /// Text only, in the secondary text colour.
        case quiet
    }

    enum Size {
        case compact, regular, large, hero
    }

    enum Shape {
        /// The system's shape for the style (a capsule on iOS 26).
        case automatic
        case rounded
        case capsule
    }

    var kind: Kind
    var size: Size = .regular
    var shape: Shape = .automatic
    var fullWidth = true
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        LDButtonBody(configuration: configuration, style: self)
    }
}

private struct LDButtonBody: View {
    let configuration: PrimitiveButtonStyle.Configuration
    let style: LDButtonStyle
    @Environment(\.theme) private var theme

    var body: some View {
        let button = Button(configuration)
            .controlSize(controlSize)
            .buttonBorderShape(borderShape)
            .buttonSizing(style.fullWidth && style.kind != .link && style.kind != .quiet ? .flexible : .fitted)
            .disabled(!style.enabled)
        switch style.kind {
        case .primary: button.buttonStyle(.glassProminent)
        case .secondary, .tonal: button.buttonStyle(.bordered)
        case .link: button.buttonStyle(.borderless)
        case .quiet: button.buttonStyle(.borderless).tint(theme.colors.mut)
        }
    }

    private var controlSize: ControlSize {
        switch style.size {
        case .compact: .small
        case .regular: .regular
        case .large: .large
        case .hero: .extraLarge
        }
    }

    private var borderShape: ButtonBorderShape {
        switch style.shape {
        case .automatic: .automatic
        case .rounded: .roundedRectangle
        case .capsule: .capsule
        }
    }
}

extension PrimitiveButtonStyle where Self == LDButtonStyle {
    static func ld(
        _ kind: LDButtonStyle.Kind,
        size: LDButtonStyle.Size = .regular,
        shape: LDButtonStyle.Shape = .automatic,
        fullWidth: Bool = true,
        enabled: Bool = true
    ) -> LDButtonStyle {
        LDButtonStyle(kind: kind, size: size, shape: shape, fullWidth: fullWidth, enabled: enabled)
    }
}

/// A round Liquid Glass button, used over media (feed header, camera).
struct GlassCircleButton: View {
    let icon: Icon
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 20
    var tint: Color? = nil
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(icon)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(theme.media.fg)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(tint.map { .regular.tint($0).interactive() } ?? .regular.interactive(), in: .circle)
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(label)
    }
}
