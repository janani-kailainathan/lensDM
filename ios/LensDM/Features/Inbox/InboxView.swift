import SwiftUI

/// Inbox: interests waiting for an answer, chats and activity in one list,
/// filtered by All / Inbox / Interest / Activity.
struct InboxView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all, chats, interests, activity
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var filter: Filter = .all
    @State private var path: [String] = []

    var body: some View {
        let c = theme.colors
        let inbox = app.inbox
        let showInterests = (filter == .all || filter == .interests) && !inbox.pendingInterests.isEmpty
        let showChats = (filter == .all || filter == .chats) && !inbox.conversations.isEmpty
        let showActivity = filter == .all || filter == .activity
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    filters
                    if inbox.isLoading {
                        SkeletonRows(count: 5)
                    } else {
                        LazyVStack(spacing: 0) {
                            if showInterests {
                                ForEach(inbox.pendingInterests, id: \.rowID) { InterestRow(interest: $0) { path = [$0] } }
                            }
                            if showChats {
                                ForEach(Array(inbox.conversations.enumerated()), id: \.element.id) { i, chat in
                                    Button { path.append(chat.id) } label: { ChatRow(chat: chat, index: i) }
                                        .buttonStyle(.plain)
                                }
                            }
                            if showActivity { ActivityList() }
                        }
                        .animation(.easeOut(duration: 0.25), value: inbox.interests)
                        if !showInterests && !showChats && !showActivity {
                            empty
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(c.bg.ignoresSafeArea())
            .tabTitle("Inbox") {
                Button { app.showToast("New chat is not built yet") } label: {
                    Image(.add)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(c.pri))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New chat")
            }
            .navigationDestination(for: String.self) { id in ChatView(conversationID: id) }
            .onAppear(perform: openPending)
            .onChange(of: app.pendingChat) { openPending() }
            .onChange(of: filter) { _, f in if f == .activity || f == .all { inbox.activitySeen = true } }
        }
    }

    private var filters: some View {
        let inbox = app.inbox
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Chip(label: "All", isOn: filter == .all) { filter = .all }
                Chip(label: inbox.unreadCount > 0 ? "Inbox \(inbox.unreadCount)" : "Inbox", isOn: filter == .chats) { filter = .chats }
                Chip(label: inbox.pendingInterests.isEmpty ? "Interest" : "Interest \(inbox.pendingInterests.count)",
                     isOn: filter == .interests) { filter = .interests }
                Chip(label: "Activity", isOn: filter == .activity) { filter = .activity }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter inbox")
    }

    private var empty: some View {
        let interests = filter == .interests
        return ContentUnavailableView(
            interests ? "No New Interests" : "No Chats Yet",
            systemImage: interests ? Icon.favoriteOutline.rawValue : Icon.forum.rawValue,
            description: Text(interests ? "When someone sends you an interest, it appears here."
                                        : "When you match with someone, your chat appears here.")
        )
        .padding(.top, 40)
    }

    /// Opens a chat another screen asked for (Message on a profile, or a
    /// debug jump).
    private func openPending() {
        if app.debugJump == .activity {
            app.debugJump = nil
            filter = .activity
        }
        if app.debugJump == .chat {
            app.debugJump = nil
            path = ["m1"]
        }
        if let id = app.pendingChat {
            app.pendingChat = nil
            path = [id]
        }
    }
}

/// A full-width inbox row: avatar in an 84pt column, content with a hairline
/// under it (iOS Messages style).
struct InboxRow<Avatar: View, Content: View>: View {
    @ViewBuilder var avatar: Avatar
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            avatar.frame(width: 84)
            HStack(spacing: 10) { content }
                .padding(.vertical, 12)
                .padding(.trailing, 16)
                .frame(minHeight: 76)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.colors.bd).frame(height: 0.5) }
        }
        .contentShape(Rectangle())
    }
}

/// "Sent you an interest", with Decline and Accept.
private struct InterestRow: View {
    let interest: Interest
    let openChat: (String) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let person = interest.person
        InboxRow {
            Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 52)
        } content: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                    if person.isVerified {
                        Image(.verified).font(.system(size: 15)).foregroundStyle(c.ok).accessibilityLabel("Verified")
                    }
                }
                Text(subtitle).textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task { await app.inbox.respond(to: interest, accept: false) }
                app.showToast("Declined. \(person.firstName) won't be told.")
            } label: {
                Image(.close).font(.system(size: 13, weight: .bold)).foregroundStyle(c.mut)
                    .frame(width: 32, height: 32).background(Circle().fill(c.fill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Decline interest from \(person.firstName)")
            Button("Accept") {
                Task {
                    if let chat = await app.accept(interest) {
                        try? await Task.sleep(for: .seconds(2.2))
                        openChat(chat)
                    }
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(c.pfg)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(c.pri))
            .buttonStyle(.plain)
        }
    }

    private var subtitle: String {
        guard let r = app.feed.report(for: interest.person) else { return "Sent you an interest" }
        let score = r.facts.isTamil ? "\(r.poruthamTotal)/10 thirukanitham" : "\(r.porondamTotal)/20 porondam"
        return "Sent you an interest · \(score) · \(r.percent)% match"
    }
}

/// One conversation in the list.
private struct ChatRow: View {
    let chat: Conversation
    let index: Int
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let last = chat.messages.last
        InboxRow {
            if chat.isGroup {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 22)).foregroundStyle(.white)
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(LinearGradient(colors: [Color(hex: 0xA2A2A7), Color(hex: 0x86868B)],
                                                             startPoint: .top, endPoint: .bottom)))
            } else {
                Avatar(initial: String(chat.name.prefix(1)), tint: tint, size: 52)
            }
        } content: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(chat.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(chat.time).font(.system(size: 14)).monospacedDigit()
                        .foregroundStyle(chat.unread ? c.pri : c.mut)
                }
                HStack(alignment: .top, spacing: 8) {
                    preview(last)
                        .textStyle(theme.type.label)
                        .foregroundStyle(c.mut)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if chat.unread {
                        Text("1")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(c.pfg)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Capsule().fill(c.pri))
                            .accessibilityLabel("Unread")
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        if let creator = app.feed.posts.map(\.creator).first(where: { $0.name == chat.name }) {
            return Color(hex: creator.tint.a)
        }
        return theme.avatarTint(index)
    }

    private func preview(_ last: ChatMessage?) -> Text {
        let c = theme.colors
        guard let last else { return Text("Say hello 👋") }
        var t = Text("")
        if last.fromMe { t = t + Text(Image(systemName: "checkmark.message.fill")).foregroundStyle(c.pri) + Text(" ") }
        if let sender = last.sender { t = t + Text("\(sender): ").foregroundStyle(c.fg) }
        if last.isVideo { t = t + Text(Image(systemName: "video.fill")) + Text(" ") }
        return t + Text(last.text)
    }
}

/// One conversation: Messages-style bubbles, a glass header and a floating
/// glass composer.
struct ChatView: View {
    let conversationID: String
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @FocusState private var focused: Bool

    private static let senderColors: [UInt32] = [0xFF9F0A, 0x30D158, 0xBF5AF2, 0x64D2FF, 0xFF375F]

    var body: some View {
        let c = theme.colors
        let inbox = app.inbox
        let chat = inbox.conversation(conversationID)
        let messages = chat?.messages ?? []
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Text(chat?.day ?? "Today")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(c.mut)
                        .padding(.top, 6).padding(.bottom, 12)
                    if messages.isEmpty, let chat { emptyCard(chat) }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { i, m in
                        let prev = i > 0 ? messages[i - 1] : nil
                        let next = i + 1 < messages.count ? messages[i + 1] : nil
                        let first = prev == nil || prev!.fromMe != m.fromMe || prev!.sender != m.sender
                        let last = next == nil || next!.fromMe != m.fromMe || next!.sender != m.sender
                        bubble(m, group: chat?.isGroup ?? false, first: first, last: last)
                            .padding(.top, i == 0 ? 0 : (first ? 8 : 2))
                            .padding(.bottom, m.liked ? 18 : 0)
                    }
                    if inbox.typingIn == conversationID {
                        TypingBubble()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { withAnimation { proxy.scrollTo("end") } }
            .onChange(of: inbox.typingIn) { withAnimation { proxy.scrollTo("end") } }
        }
        .safeAreaBar(edge: .top) { header(chat) }
        .safeAreaBar(edge: .bottom) { composer(chat) }
        .background(c.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .hidesTabBar()
        .onAppear { inbox.markRead(conversationID) }
    }

    private func firstName(_ chat: Conversation?) -> String {
        chat?.name.split(separator: " ").first.map(String.init) ?? ""
    }

    /// Back, the person and a call button, as in the design: glass circles
    /// either side and the name aligned to the left.
    private func header(_ chat: Conversation?) -> some View {
        let c = theme.colors
        let typing = app.inbox.typingIn == conversationID
        return HStack(spacing: 10) {
            headerCircle(Icon.back.rawValue, size: 20, weight: .semibold, label: "Back to chats") {
                app.inbox.stopTyping()
                dismiss()
            }
            Button { app.showToast("Chat details are not built yet") } label: {
                HStack(spacing: 8) {
                    if chat?.isGroup == true {
                        Image(systemName: "person.2.fill").font(.system(size: 15)).foregroundStyle(.white)
                            .frame(width: 36, height: 36).background(Circle().fill(Color(hex: 0x8E8E93)))
                    } else {
                        Avatar(initial: String((chat?.name ?? " ").prefix(1)), tint: avatarTint(chat), size: 36)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(chat?.name ?? "").font(.system(size: 16, weight: .semibold)).foregroundStyle(c.fg).lineLimit(1)
                        Text(typing ? "typing…" : chat?.isGroup == true ? "tap for group info" : "online")
                            .font(.system(size: 12))
                            .foregroundStyle(typing ? c.ok : c.mut)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            headerCircle("phone.fill", size: 17, weight: .regular, label: "Voice call") {
                app.showToast("Calls are not built yet")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(c.bg.ignoresSafeArea(edges: .top))
    }

    private func headerCircle(_ symbol: String, size: CGFloat, weight: Font.Weight, label: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(theme.colors.fg)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    private func avatarTint(_ chat: Conversation?) -> Color {
        if let chat, let creator = app.feed.posts.map(\.creator).first(where: { $0.name == chat.name }) {
            return Color(hex: creator.tint.a)
        }
        return theme.avatarTint(0)
    }

    private func emptyCard(_ chat: Conversation) -> some View {
        let c = theme.colors
        return VStack(spacing: 8) {
            Avatar(initial: String(chat.name.prefix(1)), tint: avatarTint(chat), size: 72)
            Text(chat.name).textStyle(theme.type.h3).foregroundStyle(c.fg)
            Text("You both said yes. Say hello to start the conversation.")
                .textStyle(theme.type.label).foregroundStyle(c.mut)
                .multilineTextAlignment(.center)
            Button("Say hello 👋") {
                Task { await app.inbox.send("Hi \(firstName(chat))! 👋", in: conversationID) }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(c.pfg)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Capsule().fill(c.pri))
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(.horizontal, 16).padding(.vertical, 20)
        .frame(width: 260)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.card))
        .padding(.top, 24)
    }

    private func bubble(_ m: ChatMessage, group: Bool, first: Bool, last: Bool) -> some View {
        let c = theme.colors
        let mine = m.fromMe
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: last && !mine ? 6 : 18,
            bottomTrailingRadius: last && mine ? 6 : 18,
            topTrailingRadius: 18,
            style: .continuous
        )
        let sender = group && !mine && first ? m.sender : nil
        return VStack(alignment: .leading, spacing: 2) {
            if let sender {
                Text(sender)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: Self.senderColors[abs(sender.unicodeScalars.reduce(0) { $0 + Int($1.value) }) % Self.senderColors.count]))
            }
            if m.isVideo {
                Stripes(a: Color(hex: 0x3A3018), b: Color(hex: 0x312815), width: 10)
                    .frame(width: 220, height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay {
                        Image(.play).font(.system(size: 28)).foregroundStyle(.white)
                            .frame(width: 52, height: 52).background(Circle().fill(.black.opacity(0.45)))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Text(m.time).font(.system(size: 11)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
                            .padding(.trailing, 8).padding(.bottom, 6)
                    }
                    .accessibilityLabel("Video")
            } else {
                // The time (and read ticks) sit in the bubble's bottom-right
                // corner; clear text of the same width keeps the last line
                // of the message clear of them.
                Text("\(m.text)\(Text(verbatim: mine ? "\u{2007}\u{2007}\(m.time)\u{2007}\u{2007}\u{2007}" : "\u{2007}\u{2007}\(m.time)").font(.system(size: 11)).foregroundStyle(.clear))")
                    .textStyle(theme.type.body)
                    .foregroundStyle(mine ? .white : c.fg)
                    .accessibilityLabel(m.text)
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 2) {
                            Text(m.time).font(.system(size: 11)).monospacedDigit()
                            if mine { ReadTicks() }
                        }
                        .foregroundStyle(mine ? .white.opacity(0.72) : c.mut)
                        .offset(x: 4, y: 3)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(mine ? "\(m.time), read" : m.time)
                    }
            }
        }
        .padding(m.isVideo ? EdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
                           : EdgeInsets(top: 7, leading: 14, bottom: 8, trailing: 12))
        .background(shape.fill(mine ? c.pri : c.bubbleIn))
        .overlay(alignment: mine ? .bottomTrailing : .bottomLeading) {
            if m.liked {
                Image(.favorite)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(hex: 0xFF375F))
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .background(Capsule().fill(c.bubbleIn))
                    .overlay(Capsule().stroke(c.bg, lineWidth: 2))
                    .offset(x: mine ? -8 : 8, y: 18)
                    .accessibilityLabel("Reacted with a heart")
            }
        }
        .onTapGesture(count: 2) {
            Haptics.tap()
            app.inbox.toggleLike(m, in: conversationID)
        }
        .contextMenu {
            Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: Icon.copy.rawValue) }
            Button { app.inbox.toggleLike(m, in: conversationID) } label: {
                Label(m.liked ? "Remove heart" : "Heart", systemImage: m.liked ? "heart.slash" : "heart")
            }
        }
        .frame(maxWidth: 300, alignment: mine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .accessibilityAction(named: m.liked ? "Remove heart" : "Heart") { app.inbox.toggleLike(m, in: conversationID) }
    }

    private func composer(_ chat: Conversation?) -> some View {
        let c = theme.colors
        let ready = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 6) {
            roundButton("plus", "Add photos or videos", fill: c.fill, fg: c.fg) {
                app.showToast("Sending photos is not built yet")
            }
            TextField("Type or hold to talk", text: $draft, axis: .vertical)
                .textStyle(theme.type.body)
                .foregroundStyle(c.fg)
                .lineLimit(1...5)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                // Return sends, like the keyboard's Send key; a multi-line
                // field would otherwise insert a new line.
                .onChange(of: draft) { _, text in
                    if text.hasSuffix("\n") {
                        draft = String(text.dropLast())
                        send()
                    }
                }
                .accessibilityLabel("Message")
                .accessibilityIdentifier("composer")
            if ready {
                roundButton("arrow.up", "Send", fill: c.fg, fg: c.bg, action: send)
            } else {
                roundButton("mic", "Dictate", fill: c.fill, fg: c.fg) { focused = true }
                roundButton("waveform", "Voice mode", fill: c.fg, fg: c.bg) {
                    app.showToast("Voice mode is not built yet")
                }
            }
        }
        .padding(4)
        .frame(minHeight: 52)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal, 16)
        // 22pt above the screen's bottom edge, as in the design; clear of
        // the keyboard while typing.
        .padding(.bottom, focused ? 8 : -12)
        .animation(.easeOut(duration: 0.15), value: ready)
    }

    private func roundButton(_ symbol: String, _ label: String, fill: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(fg)
                .frame(width: 44, height: 44)
                .background(Circle().fill(fill))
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

/// Two checkmarks: the message was read.
private struct ReadTicks: View {
    var body: some View {
        HStack(spacing: -6) {
            Image(systemName: "checkmark")
            Image(systemName: "checkmark")
        }
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(.white.opacity(0.85))
        .accessibilityHidden(true)
    }
}

/// Three dots while the other person types.
private struct TypingBubble: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(theme.colors.mut).frame(width: 7, height: 7)
                    .phaseAnimator([0.35, 1.0]) { dot, o in dot.opacity(o) } animation: { _ in
                        .easeInOut(duration: 0.5).delay(Double(i) * 0.18)
                    }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 6, bottomTrailingRadius: 18,
                                           topTrailingRadius: 18, style: .continuous).fill(theme.colors.bubbleIn))
        .accessibilityLabel("Typing")
    }
}

struct Spinner: View {
    var size: CGFloat = 22
    @Environment(\.theme) private var theme

    var body: some View {
        Text("✺")
            .font(.system(size: size))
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
