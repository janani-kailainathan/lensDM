import SwiftUI

/// The app's button looks. Use as `.buttonStyle(.ld(.primary))`.
struct LDButtonStyle: ButtonStyle {
    enum Kind {
        /// Filled with the brand colour.
        case primary
        /// Card fill.
        case secondary
        /// iOS gray fill ("tertiary fill").
        case tonal
        /// Text only, in the brand colour.
        case link
        /// Text only, in the muted colour.
        case quiet
    }

    enum Size {
        case compact, regular, large, hero
    }

    enum Shape {
        /// 12pt corners: most buttons.
        case rounded
        /// 16pt corners: the main button at the end of a form.
        case card
        case capsule
    }

    var kind: Kind
    var size: Size = .regular
    var shape: Shape = .capsule
    var fullWidth = true
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        LDButtonBody(configuration: configuration, style: self)
    }
}

private struct LDButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let style: LDButtonStyle
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let (bg, fg, border): (Color, Color, Color) = {
            if !style.enabled { return (c.fill, c.mut, .clear) }
            switch style.kind {
            case .primary: return (configuration.isPressed ? c.priPressed : c.pri, c.pfg, .clear)
            case .secondary: return (c.card, c.fg, .clear)
            case .tonal: return (c.fill, c.fg, .clear)
            case .link: return (.clear, c.pri, .clear)
            case .quiet: return (.clear, c.mut, .clear)
            }
        }()
        let height: CGFloat = switch style.size {
        case .compact: theme.metrics.buttonCompact
        case .regular: theme.metrics.button
        case .large: theme.metrics.buttonLarge
        case .hero: theme.metrics.buttonHero
        }
        let radius: CGFloat = switch style.shape {
        case .capsule: height / 2
        case .card: theme.metrics.radiusL
        case .rounded: theme.metrics.radiusM
        }
        let textStyle = style.size == .compact ? theme.type.labelStrong : theme.type.bodyStrong

        configuration.label
            .textStyle(textStyle)
            .lineLimit(1...2)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .foregroundStyle(fg)
            .padding(.horizontal, style.fullWidth ? 12 : (style.size == .compact ? 16 : 18))
            .padding(.vertical, 8)
            .frame(maxWidth: style.fullWidth ? .infinity : nil, minHeight: height)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(configuration.isPressed && style.kind != .primary ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LDButtonStyle {
    static func ld(
        _ kind: LDButtonStyle.Kind,
        size: LDButtonStyle.Size = .regular,
        shape: LDButtonStyle.Shape = .capsule,
        fullWidth: Bool = true,
        enabled: Bool = true
    ) -> LDButtonStyle {
        LDButtonStyle(kind: kind, size: size, shape: shape, fullWidth: fullWidth, enabled: enabled)
    }
}

/// A round icon button, e.g. the back and menu buttons on a profile.
struct IconButton: View {
    let icon: Icon
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 20
    var foreground: Color? = nil
    var background: Color? = nil
    var border: Color? = nil
    var blur = false
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(icon)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundStyle(foreground ?? theme.colors.fg)
                .frame(width: size, height: size)
                .background {
                    if blur {
                        Circle().fill(.ultraThinMaterial)
                            .overlay(Circle().fill(theme.media.base.opacity(0.35)))
                    } else if let background {
                        Circle().fill(background)
                    }
                }
                .overlay { if let border { Circle().strokeBorder(border, lineWidth: 1) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(minWidth: theme.metrics.tapTarget, minHeight: theme.metrics.tapTarget)
        .accessibilityLabel(label)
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
