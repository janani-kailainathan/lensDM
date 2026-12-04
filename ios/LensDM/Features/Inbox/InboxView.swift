import SwiftUI

/// Inbox: Interests, Messages and Activity, each with its own badge, so a
/// proposal never gets lost among likes.
struct InboxView: View {
    enum Section: String, CaseIterable, Identifiable {
        case interests = "Interests", messages = "Messages", activity = "Activity"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var section: Section?
    @State private var path: [String] = []

    var body: some View {
        let c = theme.colors
        let current = section ?? (app.inbox.pendingInterests.isEmpty ? .messages : .interests)
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                HStack {
                    Text("Inbox").textStyle(theme.type.h1).foregroundStyle(c.fg)
                    Spacer()
                    IconButton(icon: .editSquare, label: "New message", iconSize: 21) {
                        app.showToast("New message is not built yet")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                sectionPicker(current)
                    .padding(.horizontal, 16)
                    .padding(.top, 8).padding(.bottom, 4)

                ScrollView {
                    switch current {
                    case .interests: InterestsList(openChat: { path = [$0] })
                    case .messages: MessagesList(open: { path.append($0) })
                    case .activity: ActivityList()
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(c.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in ChatView(conversationID: id) }
            .onAppear(perform: openPending)
            .onChange(of: app.pendingChat) { openPending() }
        }
    }

    private func sectionPicker(_ current: Section) -> some View {
        let c = theme.colors
        let inbox = app.inbox
        return HStack(spacing: 0) {
            ForEach(Section.allCases) { s in
                let on = s == current
                let count = switch s {
                case .interests: inbox.pendingInterests.count
                case .messages: inbox.unreadCount
                case .activity: inbox.newActivityCount
                }
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { section = s }
                } label: {
                    HStack(spacing: 6) {
                        Text(s.rawValue).textStyle(on ? theme.type.labelStrong : theme.type.label)
                        if count > 0 { CountBadge(text: "\(count)") }
                    }
                    .foregroundStyle(on ? c.fg : c.mut)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background {
                        if on { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(c.pop) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(count > 0 ? "\(s.rawValue), \(count) new" : s.rawValue)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Opens a chat another screen asked for (Message on a profile, or a
    /// debug jump).
    private func openPending() {
        if app.debugJump == .chat {
            app.debugJump = nil
            section = .messages
            path = ["m1"]
        }
        if let id = app.pendingChat {
            app.pendingChat = nil
            section = .messages
            path = [id]
        }
    }
}

/// Interests waiting for an answer, accepted ones, and ones you sent.
private struct InterestsList: View {
    let openChat: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let inbox = app.inbox
        let received = inbox.pendingInterests
        let accepted = inbox.acceptedInterests
        let sent = inbox.sentPending
        if received.isEmpty && accepted.isEmpty && sent.isEmpty {
            EmptyState(icon: .favoriteOutline, title: "No interests yet",
                       message: "Complete your biodata so the right people find you.",
                       action: ("Complete biodata", { app.openMyProfile(tab: "details") }))
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !received.isEmpty {
                    header("Waiting for you")
                    ForEach(received, id: \.rowID) { interest in
                        row(interest, subtitle: [interest.note, interest.time].filter { !$0.isEmpty }.joined(separator: " · ")) {
                            HStack(spacing: 8) {
                                IconButton(icon: .close, label: "Decline", size: 40, iconSize: 15,
                                           background: theme.colors.card, border: theme.colors.bd) {
                                    Task { await inbox.respond(to: interest, accept: false) }
                                }
                                Button("Accept") {
                                    Task {
                                        if let chat = await app.accept(interest) {
                                            try? await Task.sleep(for: .seconds(2.4))
                                            openChat(chat)
                                        }
                                    }
                                }
                                .buttonStyle(.ld(.primary, size: .compact, fullWidth: false))
                                .fixedSize()
                            }
                        }
                    }
                }
                if !accepted.isEmpty {
                    header("Accepted")
                    ForEach(accepted, id: \.rowID) { interest in
                        row(interest, subtitle: "You can chat now") {
                            Button("Message") { openChat(inbox.openChat(with: interest.person)) }
                                .buttonStyle(.ld(.primary, size: .compact, fullWidth: false))
                                .fixedSize()
                        }
                    }
                }
                if !sent.isEmpty {
                    header("Sent")
                    ForEach(sent, id: \.rowID) { interest in
                        row(interest, subtitle: "Waiting for reply · \(interest.time)") {
                            Button("Withdraw") { Task { await inbox.withdraw(from: interest.person) } }
                                .buttonStyle(.ld(.secondary, size: .compact, fullWidth: false))
                                .fixedSize()
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.25), value: inbox.interests)
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).textStyle(theme.type.label).foregroundStyle(theme.colors.mut)
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 4)
    }

    private func row<Trailing: View>(_ interest: Interest, subtitle: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        let c = theme.colors
        let person = HStack(spacing: 12) {
            Avatar(initial: interest.person.initial, tint: Color(hex: interest.person.tint.a), size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(interest.person.name).textStyle(theme.type.bodyStrong).foregroundStyle(c.fg)
                Text(subtitle).textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // At accessibility text sizes the buttons move under the name.
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            person
            trailing()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }
}

/// Chats, with search.
private struct MessagesList: View {
    let open: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var query = ""

    var body: some View {
        let c = theme.colors
        let inbox = app.inbox
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let chats = inbox.conversations.filter {
            q.isEmpty || ($0.name + " " + $0.messages.map(\.text).joined(separator: " ")).lowercased().contains(q)
        }
        VStack(alignment: .leading, spacing: 12) {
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
            .padding(.top, 8)

            if inbox.isLoading {
                SkeletonRows(count: 4, avatar: 0)
            } else if inbox.conversations.isEmpty {
                EmptyState(icon: .forum, title: "No messages yet",
                           message: "When an interest is accepted, you can chat here.")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        Button { open(chat.id) } label: { row(chat) }
                            .buttonStyle(.plain)
                    }
                    if chats.isEmpty {
                        Text("No chats match “\(query)”.").textStyle(theme.type.body).foregroundStyle(c.mut)
                            .padding(16)
                    }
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
                Text(chat.messages.isEmpty ? "Say hello" : chat.preview)
                    .textStyle(theme.type.body)
                    .foregroundStyle(chat.unread || chat.messages.isEmpty ? c.fg : c.mut)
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
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 22) {
                        if chat?.messages.isEmpty == true {
                            EmptyState(icon: .favorite, title: "Say hello",
                                       message: "You and \(chat?.name.split(separator: " ").first.map(String.init) ?? "they") accepted each other's interest. Start with something from their videos.")
                        }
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

private extension Interest {
    /// Changes with the status, so a row fades between sections instead of
    /// sliding across with stale buttons.
    var rowID: String { "\(id)-\(status)" }
}
