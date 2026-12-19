import SwiftUI

/// Caption, cover and settings before posting.
struct NewPostView: View {
    let mode: CreateMode
    let source: Post?

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var caption = ""
    @State private var allowRemix = true

    var body: some View {
        let tint = mode == .normal ? PlaceholderTint(a: 0x2A2320, b: 0x1F1A18) : (source?.creator.tint ?? MockData.espresso)
        FormPage {
            GroupedSection {
                HStack(alignment: .top, spacing: 12) {
                    TextField("Describe your video. Add #hashtags and @mentions.", text: $caption, axis: .vertical)
                        .textStyle(theme.type.body)
                        .foregroundStyle(theme.colors.fg)
                        .lineLimit(4...6)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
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
                .padding(.vertical, 4)
            }
            GroupedSection {
                FormRow(icon: Icon.globe.rawValue, tone: .brand, title: "Who can watch", value: "Everyone")
                FormToggleRow(icon: Icon.remix.rawValue, tone: .gold, title: "Allow remixes", isOn: $allowRemix)
            }
        }
        .safeAreaBar(edge: .bottom) {
            Button("Post") { app.didPost() }
                .buttonStyle(.ld(.primary, size: .large))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
        .navigationTitle("New post")
        .navigationBarTitleDisplayMode(.inline)
    }
}
