import PhotosUI
import SwiftUI

/// A real conversation.
struct LiveChatView: View {
    static let limit = 4000
    private static let end = "end"

    let threadID: String
    let openProfile: (Creator) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var choosing = false
    @State private var picked: PhotosPickerItem?
    @State private var camera: Capture?
    @State private var refused: Access?
    @State private var viewing: UIImage?
    @State private var reporting: ChatEntry?
    @State private var loaded = false
    /// False while a profile is open on top of the chat.
    @State private var visible = false
    @State private var action: SafetyActions.Action?
    @State private var confirmsUnmatch = false
    /// Whether the newest message is in sight.
    @State private var atEnd = true
    @FocusState private var focused: Bool

    var body: some View {
        if let chat = app.chat { content(chat) }
    }

    private func content(_ chat: ChatModel) -> some View {
        let c = theme.colors
        let thread = chat.thread(threadID)
        let list = chat.entries[threadID] ?? []
        return ScrollViewReader { proxy in ScrollView {
            LazyVStack(spacing: 0) {
                if chat.hasOlder(threadID) {
                    ProgressView().padding(.vertical, 12).task(id: list.first?.id) { await chat.loadOlder(threadID) }
                }
                if !loaded && list.isEmpty {
                    ProgressView().padding(.top, 40)
                } else if list.isEmpty, let thread {
                    hello(thread.person)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, entry in
                    let before = i > 0 ? list[i - 1] : nil
                    if before.map({ !Calendar.current.isDate($0.sentAt, inSameDayAs: entry.sentAt) }) ?? true {
                        Text(ChatTime.day(entry.sentAt)).font(.system(size: 12, weight: .semibold)).foregroundStyle(c.mut)
                            .padding(.top, 14).padding(.bottom, 8)
                    }
                    ChatBubble(entry: entry, isRead: thread?.theirReadAt.map { $0 >= entry.sentAt } ?? false, chat: chat,
                               onPhoto: { viewing = $0 }, onReport: { reporting = entry },
                               onLike: { Haptics.tap(); chat.toggleLike(entry, in: threadID) },
                               onRetry: { chat.retry(entry, in: threadID) }, onDiscard: { chat.discard(entry, in: threadID) })
                        .padding(.top, before?.fromMe == entry.fromMe ? 2 : 8)
                        .padding(.bottom, entry.liked ? 16 : 0)
                }
                if chat.typing.contains(threadID) {
                    TypingBubble().frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }
                Color.clear.frame(height: 12).id(Self.end)
            }
            .padding(.horizontal, 12).padding(.top, 10)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollGeometryChange(for: Bool.self) { g in
            g.contentOffset.y + g.containerSize.height >= g.contentSize.height + g.contentInsets.bottom - 80
        } action: { _, new in atEnd = new }
        // One's own message is always shown; others only if nobody is
        // reading further up.
        .onChange(of: list.last?.id) { old, _ in
            if old != nil, list.last?.fromMe == true || atEnd { show(Self.end, proxy) }
        }
        .onChange(of: chat.typing.contains(threadID)) { _, on in if on, atEnd { show(Self.end, proxy) } }
        .onChange(of: focused) { _, on in
            guard on, atEnd else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(350)) // the keyboard is on its way
                show(Self.end, proxy)
            }
        }
        }
        .scrollDismissesKeyboard(.interactively)
        .tapClosesKeyboard()
        .safeAreaBar(edge: .bottom) { composer(chat) }
        .background(c.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if let person = thread?.person {
                    Button { openProfile(person) } label: {
                        HStack(spacing: 8) {
                            Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 32, photo: person.photo)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(person.name).font(.headline).foregroundStyle(c.fg)
                                if let at = thread?.activeAt {
                                    Text(ChatTime.active(at)).font(.caption).foregroundStyle(c.mut)
                                }
                            }
                            .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(person.name), profile")
                    .accessibilityValue(thread?.activeAt.map(ChatTime.active) ?? "")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More options", systemImage: Icon.moreHoriz.rawValue) {
                    Button("Unmatch", systemImage: "person.fill.xmark") { confirmsUnmatch = true }
                    SafetyMenuItems(isMine: false, action: $action)
                }
                .disabled(thread == nil)
            }
        }
        .hidesTabBar()
        .task {
            let id = threadID
            app.notifier?.remove { $0.conversationID == id }
            await chat.open(threadID)
            loaded = true
            while !Task.isCancelled { // when the other person was active
                await chat.loadThreads()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            chat.close(threadID)
        }
        .background {
            if let person = thread?.person {
                Color.clear
                    .modifier(SafetyActions(creator: person, action: $action))
                    .alert("Unmatch \(person.firstName)?", isPresented: $confirmsUnmatch) {
                        Button("Cancel", role: .cancel) {}
                        Button("Unmatch", role: .destructive) { Task { await app.unmatch(person) } }
                    } message: {
                        Text("The match ends for both of you.")
                    }
            }
        }
        // Unmatched or blocked, by either of the two.
        .onChange(of: visible && loaded && !chat.isLoading && chat.problem == nil && thread == nil) { _, gone in
            if gone {
                if !chat.endedByMe.contains(threadID) { app.showToast(tr("This chat has ended")) }
                dismiss()
            }
        }
        .photosPicker(isPresented: $choosing, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await sendPhoto(data)
                } else {
                    app.showToast(tr("This photo can't be opened."))
                }
            }
        }
        .accessAlert($refused)
        .fullScreenCover(item: $camera) { capture in
            CameraCapture(capture: capture) { file in
                camera = nil
                if case let .photo(data) = file { Task { await sendPhoto(data) } }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            if let viewing { PhotoPage(image: viewing) }
        }
        .confirmationDialog("Report this message", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }),
                            titleVisibility: .visible, presenting: reporting) { entry in
            ForEach(ReportReason.allCases) { reason in
                Button(reason.label) {
                    if let person = thread?.person { Task { await app.report(person, message: entry, reason: reason) } }
                }
            }
        } message: { _ in
            Text("They won't know it was you.")
        }
    }

    private func show(_ id: String, _ proxy: ScrollViewProxy) {
        Task { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .bottom) } } // after the new message is laid out
    }

    private func hello(_ person: Creator) -> some View {
        VStack(spacing: 8) {
            Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 72, photo: person.photo)
            Text(person.name).textStyle(theme.type.h3).foregroundStyle(theme.colors.fg)
            Text("You both said yes. Say hello to start the conversation.")
                .textStyle(theme.type.label).foregroundStyle(theme.colors.mut).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 260)
        .padding(.top, 32)
    }

    // MARK: Writing

    private func composer(_ chat: ChatModel) -> some View {
        let c = theme.colors
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let left = Self.limit - text.unicodeScalars.count // counted like the server
        return HStack(alignment: .bottom, spacing: 6) {
            Menu {
                Button("Choose a photo", systemImage: "photo.on.rectangle") { choosing = true }
                if Capture.photo.hasCamera { Button("Take a photo", systemImage: "camera", action: openCamera) }
            } label: {
                circle("plus", fill: c.fill, fg: c.fg)
            }
            .accessibilityLabel("Send a photo")
            TextField("Message", text: $draft, axis: .vertical)
                .textStyle(theme.type.body).foregroundStyle(c.fg)
                .lineLimit(1...5)
                .focused($focused)
                .padding(.vertical, 11)
                .onChange(of: draft) { _, new in if !new.isEmpty { chat.userTypes(in: threadID) } }
                .accessibilityIdentifier("composer")
            if left < 200 {
                Text("\(left)").textStyle(theme.type.footnote).monospacedDigit().foregroundStyle(left < 0 ? c.err : c.mut)
                    .padding(.bottom, 14).accessibilityLabel("\(left) characters left")
            }
            Button {
                draft = ""
                chat.send(text, in: threadID)
            } label: {
                circle("arrow.up", fill: text.isEmpty || left < 0 ? c.fill : c.pri, fg: text.isEmpty || left < 0 ? c.mut : c.pfg)
            }
            .buttonStyle(.plain)
            .disabled(text.isEmpty || left < 0)
            .accessibilityLabel("Send")
        }
        .padding(4)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func circle(_ symbol: String, fill: Color, fg: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(fg)
            .frame(width: 44, height: 44).background(Circle().fill(fill))
    }

    private func openCamera() {
        Task {
            refused = await Capture.refused(video: false)
            if refused == nil { camera = .photo }
        }
    }

    private func sendPhoto(_ data: Data) async {
        do {
            app.chat?.send("", jpeg: try await PhotoPreparer.jpeg(from: data), in: threadID)
        } catch {
            app.showError(error)
        }
    }
}

enum ChatTime {
    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return tr("Today") }
        if Calendar.current.isDateInYesterday(date) { return tr("Yesterday") }
        return date.text(.dateTime.weekday(.wide).day().month(.wide))
    }

    static func active(_ date: Date) -> String {
        let minutes = Int(Date.now.timeIntervalSince(date) / 60)
        if minutes < 2 { return tr("Active now") }
        return minutes < 60 ? tr("Active \(minutes) min ago") : tr("Last active: \(short(date))")
    }

    /// For the list: the time today, otherwise the day.
    static func short(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.text(time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return tr("Yesterday") }
        return date.text(.dateTime.day().month())
    }
}

private struct ChatBubble: View {
    let entry: ChatEntry
    let isRead: Bool
    let chat: ChatModel
    let onPhoto: (UIImage) -> Void
    let onReport: () -> Void
    let onLike: () -> Void
    let onRetry: () -> Void
    let onDiscard: () -> Void

    @Environment(\.theme) private var theme
    @State private var image: UIImage?
    @State private var photoFailed = false

    private var failed: Bool { if case .failed = entry.state { true } else { false } }

    var body: some View {
        let c = theme.colors, mine = entry.fromMe
        VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 4) {
                if entry.isPhoto { photo }
                if !entry.text.isEmpty {
                    Text(entry.text).textStyle(theme.type.body).foregroundStyle(mine ? c.pfg : c.fg)
                }
                HStack(spacing: 4) {
                    Text(entry.sentAt.text(time: .shortened)).monospacedDigit()
                    if mine { status }
                }
                .font(.system(size: 11)).foregroundStyle(mine ? c.pfg.opacity(0.8) : c.mut)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: entry.isPhoto ? 220 : nil)
            .padding(entry.isPhoto ? 5 : 0)
            .padding(.horizontal, entry.isPhoto ? 0 : 13).padding(.vertical, entry.isPhoto ? 0 : 8)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(mine ? c.pri : c.bubbleIn))
            .fixedSize(horizontal: shortText, vertical: false)
            .overlay(alignment: mine ? .bottomTrailing : .bottomLeading) {
                if entry.liked {
                    Image(.favorite).font(.system(size: 13)).foregroundStyle(c.pri)
                        .padding(.horizontal, 6).frame(height: 24)
                        .background(Capsule().fill(c.bubbleIn))
                        .overlay(Capsule().stroke(c.bg, lineWidth: 2))
                        .offset(x: mine ? -8 : 8, y: 16)
                }
            }
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture(count: 2) { if !mine { onLike() } }
            .onTapGesture { if let image { onPhoto(image) } }
            .contextMenu { menu }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityActions { menu }

            if failed {
                Menu {
                    Button("Send again", systemImage: "arrow.clockwise", action: onRetry)
                    Button("Delete", systemImage: "trash", role: .destructive, action: onDiscard)
                } label: {
                    Label("Not sent", systemImage: "exclamationmark.circle.fill")
                        .textStyle(theme.type.footnote).foregroundStyle(c.err)
                        .frame(minHeight: 32)
                }
            }
        }
        .frame(maxWidth: 300, alignment: mine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        .task(id: entry.serverID) {
            guard entry.isPhoto, image == nil else { return }
            image = await chat.photo(entry)
            photoFailed = image == nil && !Task.isCancelled
        }
    }

    /// Lets a short message have a narrow bubble; a long one wraps.
    private var shortText: Bool { !entry.isPhoto && entry.text.count < 28 && !entry.text.contains("\n") }

    @ViewBuilder
    private var menu: some View {
        if !entry.text.isEmpty { Button("Copy", systemImage: Icon.copy.rawValue) { UIPasteboard.general.string = entry.text } }
        if !entry.fromMe {
            Button(entry.liked ? "Remove heart" : "Heart", systemImage: entry.liked ? "heart.slash" : "heart", action: onLike)
            Button("Report", systemImage: "flag", action: onReport)
        }
    }

    private var photo: some View {
        ZStack {
            theme.colors.fill
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if photoFailed {
                Image(systemName: "photo.badge.exclamationmark").font(.system(size: 28)).foregroundStyle(theme.colors.mut)
            } else {
                ProgressView()
            }
        }
        .frame(width: 210, height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var status: some View {
        switch entry.state {
        case .sending: Image(systemName: "clock")
        case .failed: Image(systemName: "exclamationmark")
        case .sent:
            HStack(spacing: -5) {
                Image(systemName: "checkmark")
                if isRead { Image(systemName: "checkmark") }
            }
            .fontWeight(.bold)
        }
    }

    private var spoken: String {
        let state: String = switch entry.state {
        case _ where !entry.fromMe: ""
        case .sending: tr(", sending")
        case .failed: tr(", not sent")
        case .sent: isRead ? tr(", read") : tr(", sent")
        }
        let what = [entry.isPhoto ? tr("Photo") : "", entry.text].filter { !$0.isEmpty }.joined(separator: ", ")
        return "\(entry.fromMe ? tr("You: ") : "")\(what)\(state)\(entry.liked ? tr(", with a heart") : "")"
    }
}

/// A photo from a chat, on its own.
private struct PhotoPage: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Image(uiImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.ignoresSafeArea())
                .accessibilityLabel("Photo")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
