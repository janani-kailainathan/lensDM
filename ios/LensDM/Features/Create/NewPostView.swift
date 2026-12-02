import SwiftUI

/// Caption, cover and settings before posting.
struct NewPostView: View {
    let mode: CreateMode
    let source: Post?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var caption = ""
    @State private var allowRemix = true

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 20) {
            ZStack {
                Text("New post").textStyle(theme.type.h3).foregroundStyle(c.fg)
                HStack {
                    IconButton(icon: .back, label: "Back") { dismiss() }
                    Spacer()
                }
                .padding(.leading, -8)
            }
            .frame(height: 44)

            HStack(alignment: .top, spacing: 12) {
                TextField("Describe your video. Add #hashtags and @mentions.", text: $caption, axis: .vertical)
                    .textStyle(theme.type.body)
                    .foregroundStyle(c.fg)
                    .lineLimit(4...6)
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))

                let tint = mode == .normal ? PlaceholderTint(a: 0x2A2320, b: 0x1F1A18) : (source?.creator.tint ?? MockData.espresso)
                Stripes(a: Color(hex: tint.a), b: Color(hex: tint.b), width: 10)
                    .frame(width: 96, height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .bottom) {
                        Text("Edit cover").textStyle(theme.type.caption).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Capsule().fill(theme.media.base.opacity(0.75)))
                            .padding(.bottom, 8)
                    }
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(.globe).font(.system(size: 19)).foregroundStyle(c.mut)
                    Text("Who can watch").textStyle(theme.type.body).foregroundStyle(c.fg)
                    Spacer()
                    Text("Everyone").textStyle(theme.type.label).foregroundStyle(c.mut)
                }
                .padding(14)
                .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 1) }
                HStack(spacing: 12) {
                    Image(.remix).font(.system(size: 19)).foregroundStyle(c.mut)
                    Text("Allow remixes").textStyle(theme.type.body).foregroundStyle(c.fg)
                    Spacer()
                    LDSwitch(isOn: $allowRemix)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))

            Spacer()

            Button("Post") { app.didPost() }
                .buttonStyle(.ld(.primary, size: .large))
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}
