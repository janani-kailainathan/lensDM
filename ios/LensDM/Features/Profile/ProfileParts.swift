import SwiftUI

/// A round button on the edge of the profile photo.
struct PhotoBadge: View {
    let icon: Icon
    let label: String
    var prominent = true
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Button(action: action) {
            Image(icon).font(.system(size: icon == .interest ? 21 : 18, weight: .semibold))
                .foregroundStyle(prominent ? .white : c.fg)
                .frame(width: 38, height: 38)
                .background(Circle().fill(prominent ? c.pri : c.pop))
                .padding(4)
                .background(Circle().fill(c.bg))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A score in a ring, or a sign in its place.
struct ScoreRing: View {
    var text: String? = nil
    var symbol: String? = nil
    var fraction = 0.0
    var color = Color.clear
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        ZStack {
            Circle().stroke(c.fill, lineWidth: 5)
            Circle().trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let text {
                Text(text).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(c.fg)
                    .minimumScaleFactor(0.7).lineLimit(1).padding(.horizontal, 7)
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(c.pri)
            }
        }
        .frame(width: 42, height: 42)
        .padding(3)
        .contentShape(Circle())
    }
}

/// All profile photos of a person, one at a time.
struct ProfilePhotosPage: View {
    let photos: [URL]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView {
                ForEach(Array(photos.enumerated()), id: \.element) { i, url in
                    RemoteImage(url: url) { phase in
                        if case let .loaded(image) = phase {
                            image.resizable().scaledToFit()
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("Photo \(i + 1) of \(photos.count)")
                    .accessibilityAddTraits(.isImage)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
            .background(Color.black.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
