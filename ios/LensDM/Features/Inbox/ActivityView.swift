import SwiftUI

/// Likes, comments and remixes. Interests have their own rows.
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
                Stripes(a: Color(hex: app.me.tint.a), b: Color(hex: app.me.tint.b), width: 6)
                    .frame(width: 36, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
        }
        .onAppear { inbox.activitySeen = true }
    }
}
