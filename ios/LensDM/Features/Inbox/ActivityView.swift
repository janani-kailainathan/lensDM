import SwiftUI

/// Follows, likes, comments and remixes. Interests have their own rows.
struct ActivityList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let inbox = app.inbox
        ForEach(Array(inbox.activity.enumerated()), id: \.element.id) { i, item in
            InboxRow {
                Avatar(initial: item.initial, tint: theme.avatarTint(i), size: 52)
            } content: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                    Text("\(item.text) · \(item.time)")
                        .textStyle(theme.type.label).foregroundStyle(c.mut)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if item.hasAction {
                    let done = inbox.accepted.contains(item.id)
                    Button(done ? "Following" : "Follow Back") {
                        Haptics.tap()
                        if done { inbox.accepted.remove(item.id) } else { inbox.accepted.insert(item.id) }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(done ? c.fg : c.pfg)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Capsule().fill(done ? c.fill : c.pri))
                    .buttonStyle(.plain)
                } else {
                    Stripes(a: Color(hex: app.me.tint.a), b: Color(hex: app.me.tint.b), width: 6)
                        .frame(width: 36, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .onAppear { inbox.activitySeen = true }
    }
}
