import SwiftUI

/// Activity opened from the bell on Home: the same list as Inbox › Activity.
struct ActivityView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                IconButton(icon: .back, label: "Back") { dismiss() }
                Text("Activity").textStyle(theme.type.h1).foregroundStyle(c.fg)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 50)

            ScrollView { LazyVStack(spacing: 0) { ActivityList() } }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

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
                    Text("\(item.text.prefix(1).uppercased() + item.text.dropFirst()) · \(item.time)")
                        .textStyle(theme.type.label).foregroundStyle(c.mut)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if item.hasAction {
                    let done = inbox.accepted.contains(item.id)
                    Button(done ? "Following" : "Follow back") {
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
