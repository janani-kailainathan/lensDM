import SwiftUI

/// Diagonal stripes, the prototype's stand-in for photos and videos.
/// Replaced by real media once posts come from the backend.
struct Stripes: View {
    var a: Color
    var b: Color
    var width: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(b))
            // Bands run from top-right to bottom-left, like CSS
            // repeating-linear-gradient(135deg, a 0 w, b w 2w).
            let step = width * 2 * 2.squareRoot()
            let band = width * 2.squareRoot()
            var x: CGFloat = 0
            var path = Path()
            while x < size.width + size.height {
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x + band, y: 0))
                path.addLine(to: CGPoint(x: x + band - size.height, y: size.height))
                path.addLine(to: CGPoint(x: x - size.height, y: size.height))
                path.closeSubpath()
                x += step
            }
            context.fill(path, with: .color(a))
        }
        .accessibilityHidden(true)
    }
}

/// Dashed monospace label naming what a placeholder stands for.
struct PlaceholderLabel: View {
    let text: String
    var color: Color? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        let fg = color ?? theme.media.fg
        Text(text)
            .textStyle(theme.type.mono)
            .multilineTextAlignment(.center)
            .foregroundStyle(fg.opacity(0.6))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(fg.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .accessibilityHidden(true)
    }
}

/// Shows a `MediaSource`: stripes for mock media, a remote image otherwise.
struct MediaView: View {
    let source: MediaSource
    var stripeWidth: CGFloat = 16
    var showsLabel = true
    /// Shows all of a real photo instead of filling the frame.
    var fits = false
    @Environment(\.theme) private var theme

    var body: some View {
        switch source {
        case let .placeholder(label, tint):
            Stripes(a: Color(hex: tint.a), b: Color(hex: tint.b), width: stripeWidth)
                .overlay { if showsLabel { PlaceholderLabel(text: label) } }
        case let .remote(url):
            RemoteImage(url: url) { phase in
                switch phase {
                case let .loaded(image):
                    image.resizable().aspectRatio(contentMode: fits ? .fit : .fill)
                case .failed:
                    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 30)).foregroundStyle(theme.media.fgMuted)
                        .accessibilityLabel("This photo could not be loaded")
                case .loading:
                    theme.media.base.overlay { ProgressView().tint(theme.media.fgMuted) }
                }
            }
        }
    }
}
