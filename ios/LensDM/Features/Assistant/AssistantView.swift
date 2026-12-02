import SwiftUI

/// The LDM tab: an assistant for match advice and video ideas.
struct AssistantView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var draft = ""

    var body: some View {
        let c = theme.colors
        let model = app.assistant
        VStack(spacing: 0) {
            HStack {
                IconButton(icon: .notes, label: "Past chats", size: 48, iconSize: 20, background: c.pop, border: c.bd) {
                    app.showToast("Past chats are not built yet")
                }
                Spacer()
                IconButton(icon: model.incognito ? .incognitoFill : .incognito,
                           label: model.incognito ? "Turn off incognito" : "Incognito chat",
                           size: 48, iconSize: 20,
                           foreground: model.incognito ? c.bg : c.fg,
                           background: model.incognito ? c.fg : c.pop, border: c.bd) {
                    model.incognito.toggle()
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 60)

            if model.messages.isEmpty {
                VStack(spacing: 18) {
                    Text("✺").font(.custom(FontFace.name(.sans, .regular), size: 56)).foregroundStyle(c.pri).accessibilityHidden(true)
                    Text(model.greeting).textStyle(theme.type.display).foregroundStyle(c.fg)
                    if model.incognito {
                        Text("This chat won't be saved to your history.").textStyle(theme.type.body).foregroundStyle(c.mut)
                    }
                    Button { app.showToast("Upgrades are not built yet") } label: {
                        Text("LensDM Free · \(Text("Upgrade").font(theme.type.bodyStrong.font(dynamicType)).foregroundStyle(c.fg))")
                            .textStyle(theme.type.body)
                            .foregroundStyle(c.mut)
                            .padding(.horizontal, 20)
                            .frame(height: 40)
                            .background(Capsule().fill(c.pop))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            ForEach(model.messages) { message in
                                if message.mine {
                                    HStack {
                                        Spacer(minLength: 60)
                                        Text(message.text)
                                            .textStyle(theme.type.body)
                                            .foregroundStyle(c.fg)
                                            .padding(.horizontal, 16).padding(.vertical, 10)
                                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(c.pop))
                                    }
                                } else {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(message.text).textStyle(theme.type.bodyLarge).foregroundStyle(c.fg)
                                        HStack(spacing: 2) {
                                            action(.copy, "Copy") {
                                                UIPasteboard.general.string = message.text
                                                app.showToast("Copied")
                                            }
                                            action(.videocam, "Record with this idea") { app.startCreate(.normal, source: nil) }
                                        }
                                        .padding(.leading, -8)
                                    }
                                }
                            }
                            if model.thinking { Spinner(size: 24) }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.messages.count) { withAnimation { proxy.scrollTo("end") } }
                    .onChange(of: model.thinking) { withAnimation { proxy.scrollTo("end") } }
                }
            }

            composer
        }
        .background(c.bg.ignoresSafeArea())
    }

    private func action(_ icon: Icon, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(icon).font(.system(size: 15)).foregroundStyle(theme.colors.mut).frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var composer: some View {
        let c = theme.colors
        let ready = !draft.trimmingCharacters(in: .whitespaces).isEmpty
        return HStack(spacing: 8) {
            circle(.add, "Add photos or videos", fill: c.pop, fg: c.fg) { app.showToast("Attachments are not built yet") }
            TextField("Type or hold to talk", text: $draft)
                .textStyle(theme.type.body)
                .foregroundStyle(c.fg)
                .submitLabel(.send)
                .onSubmit(send)
            if ready {
                circle(.arrowUpward, "Send", fill: theme.media.fg, fg: theme.media.base, weight: .semibold, action: send)
            } else {
                circle(.mic, "Dictate", fill: c.pop, fg: c.fg) { app.showToast("Dictation is not built yet") }
                circle(.voice, "Voice mode", fill: theme.media.fg, fg: theme.media.base) { app.showToast("Voice mode is not built yet") }
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 62)
        .background(Capsule().fill(c.card))
        .overlay(Capsule().strokeBorder(c.bd, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
        .padding(.horizontal, 16).padding(.bottom, 14)
    }

    private func circle(_ icon: Icon, _ label: String, fill: Color, fg: Color, weight: Font.Weight = .regular,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(icon).font(.system(size: 20, weight: weight)).foregroundStyle(fg)
                .frame(width: 48, height: 48)
                .background(Circle().fill(fill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func send() {
        let text = draft
        draft = ""
        Task { await app.assistant.send(text) }
    }
}
