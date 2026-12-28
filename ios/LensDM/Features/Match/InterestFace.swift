import SwiftUI

/// How the interest button looks: a ring for sending and accepting, and what
/// comes after. The same for real and sample people.
struct InterestFace: View {
    enum Style {
        case button
        /// Just the icon, on the edge of the profile photo.
        case photo
        /// Over a post in the feed, under the heart.
        case rail
        /// Beside the heart on a post's own page.
        case inline
    }

    let state: AppModel.InterestState
    var style = Style.button
    var size: LDButtonStyle.Size = .regular
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors, m = theme.media
        let (label, short, icon): (String, String, Icon) = switch state {
        case .none: (tr("Send interest"), tr("Interest"), .interest)
        case .sent: (tr("Interest sent"), tr("Sent"), .interest)
        case .received: (tr("Accept interest"), tr("Accept"), .interest)
        case .accepted: (tr("Message"), tr("Message"), .chatBubble)
        }
        let prominent = state != .sent
        switch style {
        case .button:
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(state == .sent ? .check : icon).font(.system(size: 17))
                    Text(label)
                }
            }
            .buttonStyle(.ld(prominent ? .primary : .tonal, size: size))
        case .photo:
            PhotoBadge(icon: state == .sent ? .check : icon, label: label, prominent: prominent, action: action)
        case .rail:
            // White until there is an interest, then red, as the heart does.
            Button(action: action) {
                VStack(spacing: 4) {
                    Image(icon).font(.system(size: 30))
                        .foregroundStyle(state == .none || state == .accepted ? m.fg : m.accent)
                        .frame(width: 36, height: 36)
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    Text(short).textStyle(theme.type.railCount).foregroundStyle(m.fg)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        case .inline:
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(icon)
                    Text(short)
                }
                .textStyle(theme.type.bodyStrong)
                .foregroundStyle(state == .none || state == .accepted ? c.fg : c.pri)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }
    }
}
