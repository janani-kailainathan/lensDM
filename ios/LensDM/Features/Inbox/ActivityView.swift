import SwiftUI

/// Follows, likes, comments, remixes and interests.
struct ActivityView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let c = theme.colors
        let inbox = app.inbox
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                IconButton(icon: .back, label: "Back") { dismiss() }
                Text("Activity").textStyle(theme.type.h1).foregroundStyle(c.fg)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 50)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(inbox.activity.enumerated()), id: \.element.id) { i, item in
                        HStack(spacing: 12) {
                            Avatar(initial: item.initial, tint: theme.avatarTint(i), size: 48)
                            Text("\(Text(item.name).font(theme.type.bodyStrong.font(dynamicType))) \(item.text) \(Text(item.time).font(theme.type.label.font(dynamicType)).foregroundStyle(c.mut))")
                                .textStyle(theme.type.body)
                                .foregroundStyle(c.fg)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if item.hasAction {
                                let done = inbox.accepted.contains(item.id)
                                Button(item.kind == .interest ? (done ? "Accepted" : "Accept") : (done ? "Friends" : "Follow back")) {
                                    if done { inbox.accepted.remove(item.id) } else { inbox.accepted.insert(item.id) }
                                }
                                .buttonStyle(.ld(done ? .secondary : .primary, size: .compact, fullWidth: false))
                            } else {
                                Stripes(a: Color(hex: app.me.tint.a), b: Color(hex: app.me.tint.b), width: 6)
                                    .frame(width: 42, height: 56)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 1) }
                    }
                }
            }
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}
