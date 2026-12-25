import SwiftUI
import UIKit

/// Light taps of the phone for key moments: like, send and accept an interest.
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func pop() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - Loading

/// A soft light sweeping across placeholder shapes while content loads.
struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, .white.opacity(0.12), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.6)
                            .offset(x: phase * geo.size.width * 1.6)
                    }
                    .mask(content)
                }
            }
            .onAppear {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 }
            }
            .accessibilityLabel("Loading")
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }
}

/// A rounded grey bar standing in for a line of text.
struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var color: Color
    var body: some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(color)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Placeholder rows for lists (inbox, activity, comments).
struct SkeletonRows: View {
    var count = 5
    var avatar: CGFloat = 48
    @Environment(\.theme) private var theme

    var body: some View {
        let fill = theme.colors.pop
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 12) {
                    Circle().fill(fill).frame(width: avatar, height: avatar)
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonBar(width: [140, 110, 170, 120, 150][i % 5], color: fill)
                        SkeletonBar(width: [220, 190, 240, 170, 200][i % 5], height: 10, color: fill)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
        .shimmering()
    }
}

/// Placeholder for one feed post while the first page loads.
struct FeedSkeleton: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let fill = theme.media.fg.opacity(0.12)
        ZStack(alignment: .bottomLeading) {
            theme.media.base
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(width: 140, height: 16, color: fill)
                SkeletonBar(width: 200, height: 24, color: fill)
                SkeletonBar(width: 260, color: fill)
                SkeletonBar(width: 220, color: fill)
            }
            .padding(.leading, 14).padding(.bottom, 28)
            VStack(spacing: 22) {
                ForEach(0..<5, id: \.self) { _ in Circle().fill(fill).frame(width: 40, height: 40) }
            }
            .padding(.trailing, 20).padding(.bottom, 120)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .shimmering()
    }
}

// MARK: - Empty states

/// What to show when a list has nothing yet, with an optional next step.
struct EmptyState: View {
    let icon: Icon
    let title: String
    let message: String
    var action: (label: String, perform: () -> Void)?
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        VStack(spacing: 10) {
            Image(icon)
                .font(.system(size: 28))
                .foregroundStyle(c.pri)
                .frame(width: 64, height: 64)
                .background(Circle().fill(c.pop))
                .padding(.bottom, 4)
            Text(title).textStyle(theme.type.h2).foregroundStyle(c.fg)
            Text(message).textStyle(theme.type.body).foregroundStyle(c.mut)
            if let action {
                Button(action.label, action: action.perform)
                    .buttonStyle(.ld(.primary, size: .compact, shape: .capsule, fullWidth: false))
                    .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32).padding(.vertical, 40)
    }
}

// MARK: - Celebration

/// Shown briefly after accepting an interest.
struct CelebrationView: View {
    let name: String
    var chats = true
    let dismiss: () -> Void
    @Environment(\.theme) private var theme
    @State private var appeared = false

    var body: some View {
        let c = theme.colors
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea().onTapGesture(perform: dismiss)
            ZStack {
                ForEach(0..<8, id: \.self) { i in
                    Image(.favorite)
                        .font(.system(size: CGFloat(14 + (i % 3) * 6)))
                        .foregroundStyle(i % 2 == 0 ? c.pri : c.gold)
                        .offset(x: appeared ? cos(Double(i) / 8 * 2 * .pi) * 120 : 0,
                                y: appeared ? sin(Double(i) / 8 * 2 * .pi) * 120 - 20 : 0)
                        .opacity(appeared ? 0 : 1)
                }
                VStack(spacing: 12) {
                    Image(.favorite)
                        .font(.system(size: 34))
                        .foregroundStyle(c.pfg)
                        .frame(width: 72, height: 72)
                        .background(Circle().fill(c.pri))
                        .scaleEffect(appeared ? 1 : 0.4)
                    Text("Interest accepted").textStyle(theme.type.h2).foregroundStyle(c.fg)
                    Text(chats ? "You and \(name) can now chat." : "You and \(name) are now matched.").textStyle(theme.type.body).foregroundStyle(c.mut)
                }
                .multilineTextAlignment(.center)
                .padding(28)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(c.card))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
                .padding(.horizontal, 40)
            }
        }
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.4)) { appeared = true }
            Task {
                try? await Task.sleep(for: .seconds(2.2))
                dismiss()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isModal)
    }
}
