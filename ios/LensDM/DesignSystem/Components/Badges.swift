import SwiftUI

/// Round avatar with the person's initial, used until profile photos exist.
struct Avatar: View {
    let initial: String
    var tint: Color
    var size: CGFloat = 50
    var ring: Color? = nil
    var ringWidth: CGFloat = 2
    @Environment(\.theme) private var theme

    var body: some View {
        Text(initial)
            .font(TextStyle(family: .serif, weight: .semibold, size: size * 0.4).font())
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(Circle().fill(tint))
            .overlay { if let ring { Circle().strokeBorder(ring, lineWidth: ringWidth) } }
            .accessibilityHidden(true)
    }
}

/// "VERIFIED" pill shown over media.
struct VerifiedPill: View {
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(spacing: 3) {
            Image(.verified).font(.system(size: 12))
            Text("Verified").textStyle(theme.type.badge)
        }
        .foregroundStyle(theme.media.verified)
        .padding(.leading, 5).padding(.trailing, 7).padding(.vertical, 3)
        .background(Capsule().fill(theme.media.verifiedBg))
    }
}

/// "FEATURED" outline pill shown over media.
struct FeaturedPill: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Text("Featured")
            .textStyle(theme.type.badge)
            .foregroundStyle(theme.media.fg)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .overlay(Capsule().strokeBorder(theme.media.gold, lineWidth: 1))
    }
}

/// Small count badge (unread messages, new activity).
struct CountBadge: View {
    let text: String
    @Environment(\.theme) private var theme
    var body: some View {
        Text(text)
            .textStyle(theme.type.badge)
            .foregroundStyle(theme.colors.pfg)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(theme.colors.pri))
    }
}

/// Filled pie showing a percentage, with a hole in the middle for the label.
struct MatchRing<Label: View>: View {
    let fraction: Double
    var size: CGFloat = 58
    var thickness: CGFloat = 5
    var hole: Color
    @ViewBuilder var label: Label
    @Environment(\.theme) private var theme

    var body: some View {
        let f = min(max(fraction, 0), 1)
        Circle()
            .fill(AngularGradient(
                stops: [
                    .init(color: theme.colors.pri, location: 0),
                    .init(color: theme.colors.pri, location: f),
                    .init(color: theme.colors.pop, location: f),
                    .init(color: theme.colors.pop, location: 1),
                ],
                center: .center,
                startAngle: .degrees(-90),
                endAngle: .degrees(270)
            ))
            .frame(width: size, height: size)
            .overlay {
                Circle().fill(hole)
                    .frame(width: size - thickness * 2, height: size - thickness * 2)
                    .overlay { label }
            }
    }
}

/// Brief message at the top of the screen.
struct ToastView: View {
    let message: String
    @Environment(\.theme) private var theme
    var body: some View {
        Text(message)
            .textStyle(theme.type.bodyMedium)
            .multilineTextAlignment(.center)
            .foregroundStyle(theme.media.base)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.media.fg))
            .shadow(color: .black.opacity(0.35), radius: 15, y: 10)
            .padding(.horizontal, 24)
            .accessibilityAddTraits(.isStaticText)
    }
}
