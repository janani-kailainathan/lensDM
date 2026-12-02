import SwiftUI

/// "Let's DM": the list of chats.
struct InboxView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var path: [String] = []

    var body: some View {
        let c = theme.colors
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let chats = app.inbox.conversations.filter {
            q.isEmpty || ($0.name + " " + $0.messages.map(\.text).joined(separator: " ")).lowercased().contains(q)
        }
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Let's DM").textStyle(theme.type.h1).foregroundStyle(c.fg)
                        Spacer()
                        IconButton(icon: .editSquare, label: "New message", iconSize: 21) {
                            app.showToast("New message is not built yet")
                        }
                    }
                    .padding(.horizontal, 16)

                    HStack(spacing: 8) {
                        Image(.search).font(.system(size: 16)).foregroundStyle(c.mut)
                        TextField("Search chats", text: $query)
                            .textStyle(theme.type.body)
                            .foregroundStyle(c.fg)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Capsule().fill(c.card))
                    .overlay(Capsule().strokeBorder(c.bd, lineWidth: 1))
                    .padding(.horizontal, 16)

                    Text("Recents").textStyle(theme.type.label).foregroundStyle(c.mut)
                        .padding(.horizontal, 16).padding(.top, 6)

                    LazyVStack(spacing: 0) {
                        ForEach(chats) { chat in
                            Button { path.append(chat.id) } label: { row(chat) }
                                .buttonStyle(.plain)
                        }
                        if chats.isEmpty {
                            Text("No chats match “\(query)”.").textStyle(theme.type.body).foregroundStyle(c.mut)
                                .padding(16)
                        }
                    }
                    .padding(.top, -8)
                }
                .padding(.top, 8)
            }
            .background(c.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in ChatView(conversationID: id) }
            .onAppear {
                if app.debugJump == .chat {
                    app.debugJump = nil
                    path = ["m1"]
                }
            }
        }
    }

    private func row(_ chat: Conversation) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(chat.name)
                    .textStyle(chat.unread ? theme.type.bodyStrong : theme.type.bodyMedium)
                    .foregroundStyle(c.fg)
                Text(chat.preview)
                    .textStyle(theme.type.body)
                    .foregroundStyle(chat.unread ? c.fg : c.mut)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Text(chat.time).textStyle(theme.type.label).foregroundStyle(c.mut)
                if chat.unread {
                    Circle().fill(c.pri).frame(width: 9, height: 9).accessibilityLabel("Unread")
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// One conversation.
struct ChatView: View {
    let conversationID: String
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        let c = theme.colors
        let inbox = app.inbox
        let chat = inbox.conversation(conversationID)
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                IconButton(icon: .back, label: "Back to chats") {
                    inbox.stopTyping()
                    dismiss()
                }
                Button { app.showToast("Chat details are not built yet") } label: {
                    HStack(spacing: 2) {
                        Text(chat?.name ?? "").textStyle(theme.type.bodyMedium).lineLimit(1)
                        Image(.expandMore).font(.system(size: 13)).foregroundStyle(c.mut)
                    }
                    .foregroundStyle(c.fg)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                IconButton(icon: .editSquare, label: "New message", iconSize: 20) {
                    app.showToast("New message is not built yet")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 50)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        ForEach(chat?.messages ?? []) { message in
                            bubble(message, group: chat?.isGroup ?? false)
                        }
                        if inbox.typingIn == conversationID {
                            HStack(spacing: 8) {
                                Spinner()
                                Text("\(chat?.isGroup == true ? "Someone" : (chat?.name.split(separator: " ").first.map(String.init) ?? "")) is typing")
                                    .textStyle(theme.type.label).foregroundStyle(c.mut)
                            }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat?.messages.count) { withAnimation { proxy.scrollTo("end") } }
                .onChange(of: inbox.typingIn) { withAnimation { proxy.scrollTo("end") } }
                .onAppear { proxy.scrollTo("end") }
            }

            composer(placeholder: "Message \(chat?.name.split(separator: " ").first.map(String.init) ?? "")")
        }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            inbox.markRead(conversationID)
            app.tabBarHidden = true
        }
        .onDisappear { app.tabBarHidden = false }
    }

    @ViewBuilder
    private func bubble(_ m: ChatMessage, group: Bool) -> some View {
        let c = theme.colors
        if m.fromMe {
            HStack {
                Spacer(minLength: 60)
                Text(m.text)
                    .textStyle(theme.type.body)
                    .foregroundStyle(c.fg)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(c.pop))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if group, let sender = m.sender {
                    Text(sender).textStyle(theme.type.label).foregroundStyle(c.mut)
                }
                if m.isVideo {
                    Stripes(a: Color(hex: 0x3A3018), b: Color(hex: 0x312815), width: 10)
                        .frame(width: 150, height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay { Image(.playCircle).font(.system(size: 40)).foregroundStyle(theme.media.fg) }
                        .accessibilityLabel("Video")
                }
                Text(m.text).textStyle(theme.type.body).foregroundStyle(c.fg)
                HStack(spacing: 2) {
                    smallAction(.copy, "Copy", tint: c.mut) {
                        UIPasteboard.general.string = m.text
                        app.showToast("Copied")
                    }
                    smallAction(m.liked ? .favorite : .favoriteOutline, m.liked ? "Unlike" : "Like",
                                tint: m.liked ? c.pri : c.mut) {
                        app.inbox.toggleLike(m, in: conversationID)
                    }
                }
                .padding(.leading, -8)
            }
        }
    }

    private func smallAction(_ icon: Icon, _ label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(icon).font(.system(size: 15)).foregroundStyle(tint).frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func composer(placeholder: String) -> some View {
        let c = theme.colors
        let ready = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            TextField(placeholder, text: $draft, axis: .vertical)
                .textStyle(theme.type.body)
                .foregroundStyle(c.fg)
                .lineLimit(1...5)
                .accessibilityIdentifier("composer")
                .submitLabel(.send)
                .onChange(of: draft) { _, text in
                    // The keyboard's Send key arrives as a newline in a
                    // multi-line field: treat it as send, as in the design.
                    if text.hasSuffix("\n") {
                        draft = String(text.dropLast())
                        send()
                    }
                }
            HStack(spacing: 6) {
                roundButton(.add, "Add", outlined: true) { app.showToast("Attachments are not built yet") }
                roundButton(.movie, "Share a video", outlined: true) { app.showToast("Attachments are not built yet") }
                Spacer()
                if ready {
                    Button(action: send) {
                        Image(.arrowUpward).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(c.pfg).frame(width: 36, height: 36)
                            .background(Circle().fill(c.pri))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Send")
                } else {
                    roundButton(.mic, "Voice message", outlined: false) { app.showToast("Voice messages are not built yet") }
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.top, 12).padding(.bottom, 10)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(c.card))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func roundButton(_ icon: Icon, _ label: String, outlined: Bool, action: @escaping () -> Void) -> some View {
        let c = theme.colors
        return Button(action: action) {
            Image(icon).font(.system(size: 17)).foregroundStyle(c.fg)
                .frame(width: 36, height: 36)
                .background(Circle().fill(outlined ? .clear : c.pop))
                .overlay { if outlined { Circle().strokeBorder(c.bd, lineWidth: 1) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func send() {
        let text = draft
        draft = ""
        Task { await app.inbox.send(text, in: conversationID) }
    }
}

/// The ✺ mark, spinning while someone is typing or the assistant is thinking.
struct Spinner: View {
    var size: CGFloat = 22
    @Environment(\.theme) private var theme

    var body: some View {
        Text("✺")
            .font(.custom(FontFace.name(.sans, .regular), size: size))
            .foregroundStyle(theme.colors.pri)
            .phaseAnimator([0.0, 360.0]) { view, angle in
                view.rotationEffect(.degrees(angle))
            } animation: { angle in
                angle == 0 ? nil : .linear(duration: 1.6)
            }
            .accessibilityLabel("Thinking")
    }
}
