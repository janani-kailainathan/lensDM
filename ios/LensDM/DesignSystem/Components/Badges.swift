import SwiftUI

/// Round avatar with the person's initial, used until profile photos exist.
struct Avatar: View {
    let initial: String
    var tint: Color
    var size: CGFloat = 50
    var ring: Color? = nil
    var ringWidth: CGFloat = 2
    var photo: URL? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        Text(initial)
            .font(theme.type.initials(size: size * 0.4).font())
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(Circle().fill(tint))
            .overlay { if let photo { RemotePhoto(url: photo).clipShape(Circle()) } }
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

/// A ring showing a percentage, with the label in the middle. Fills from
/// zero when it first appears.
struct MatchRing<Label: View>: View {
    let fraction: Double
    var size: CGFloat = 58
    var thickness: CGFloat = 5
    var hole: Color
    var animated = true
    @ViewBuilder var label: Label
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        let f = min(max(fraction, 0), 1)
        ZStack {
            Circle().fill(hole)
            Circle().stroke(theme.colors.pop, lineWidth: thickness)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(theme.colors.pri, style: StrokeStyle(lineWidth: thickness, lineCap: .round))
                .rotationEffect(.degrees(-90))
            label
        }
        .padding(thickness / 2)
        .frame(width: size, height: size)
        .onAppear {
            if animated && !reduceMotion {
                withAnimation(.easeOut(duration: 0.9).delay(0.15)) { shown = f }
            } else {
                shown = f
            }
        }
        .onChange(of: f) { _, new in withAnimation(.easeOut(duration: 0.4)) { shown = new } }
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
