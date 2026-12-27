import SwiftUI

/// The Inbox of a real account: requests to answer, chats, and requests
/// still waiting for an answer.
struct RequestsView: View {
    enum Route: Hashable { case chat(String), profile(Creator), post(Post), activity }

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var path: [Route] = []
    /// The request being answered.
    @State private var busy: String?
    @State private var activity = ActivityModel()

    var body: some View {
        let c = theme.colors, inbox = app.inbox
        let top = path.last // read here, or the pages below would see an old path
        NavigationStack(path: $path) {
            FormPage {
                let chats = app.chat?.threads ?? []
                GroupedSection { activityRow }
                if inbox.isLoading || app.chat?.isLoading == true {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                } else if let problem = inbox.problem ?? app.chat?.problem {
                    note(problem)
                    GroupedSection { Button("Try again") { Task { await refresh() } } }
                } else if inbox.interests.isEmpty && chats.isEmpty {
                    note(tr("When someone sends you an interest, or accepts yours, you'll see it here."))
                }
                if app.notifier?.permission == .notDetermined {
                    GroupedSection(footer: tr("Get told about new interests, matches and messages.")) {
                        Button("Turn on notifications") { Task { await app.notifier?.ask() } }
                    }
                }
                if !inbox.pendingInterests.isEmpty {
                    GroupedSection(header: tr("Interested in you"), uppercaseHeader: false) {
                        ForEach(inbox.pendingInterests) { interest in
                            VStack(alignment: .leading, spacing: 10) {
                                row(interest.person, interest.note)
                                HStack(spacing: 10) {
                                    Button("Decline") { answer(interest) { await app.declineRequest(interest) } }
                                        .buttonStyle(.ld(.tonal, size: .compact))
                                        .accessibilityLabel("Decline \(interest.person.firstName)")
                                    Button("Accept") { answer(interest) { await app.acceptRequest(interest) } }
                                        .buttonStyle(.ld(.primary, size: .compact))
                                        .accessibilityLabel("Accept \(interest.person.firstName)")
                                }
                                .disabled(busy == interest.id)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                if !chats.isEmpty {
                    GroupedSection(header: tr("Chats"), uppercaseHeader: false) {
                        ForEach(chats) { chatRow($0) }
                    }
                }
                if !inbox.sentPending.isEmpty {
                    GroupedSection(header: tr("Waiting for an answer"), uppercaseHeader: false) {
                        ForEach(inbox.sentPending) { row($0.person, $0.note) }
                    }
                }
            }
            .refreshable { await refresh() }
            .task { await activity.load(app) }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Inbox")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .chat(id): LiveChatView(threadID: id) { path.append(.profile($0)) }
                case let .profile(creator):
                    ProfileView(subject: .creator(creator), onPost: { path.append(.post($0)) },
                                isTopmost: top == .profile(creator))
                case let .post(post): PostPage(post: post).hidesTabBar()
                case .activity:
                    LiveActivityView(model: activity, openPerson: { path.append(.profile($0)) }, openPost: { path.append(.post($0)) })
                }
            }
            .onAppear {
                openPending()
                app.notifier?.remove { $0.kind == .interest }
            }
            .onChange(of: app.pendingChat) { openPending() }
            .onChange(of: app.showsInboxTop) { openPending() }
        }
    }

    private func refresh() async {
        await app.inbox.load()
        await app.chat?.loadThreads()
        await activity.load(app)
    }

    private var activityRow: some View {
        let c = theme.colors
        return Button { path.append(.activity) } label: {
            FormRow(icon: "heart.fill", tone: .neutral, title: tr("Activity"),
                    value: activity.new > 0 ? tr("\(activity.new) new") : "", accessory: .chevron)
        }
        .buttonStyle(.plain)
        .foregroundStyle(c.fg)
        .accessibilityElement(children: .combine)
    }

    /// Opens a chat another screen asked for.
    private func openPending() {
        if app.showsInboxTop {
            app.showsInboxTop = false
            path = []
        }
        guard let id = app.pendingChat else { return }
        app.pendingChat = nil
        path = [.chat(id)]
    }

    private func chatRow(_ thread: ChatThread) -> some View {
        let c = theme.colors, unread = thread.unread > 0, typing = app.chat?.typing.contains(thread.id) ?? false
        let last = thread.last.map { ($0.fromMe ? tr("You: ") : "") + $0.preview } ?? tr("Say hello 👋")
        return Button { path.append(.chat(thread.id)) } label: {
            HStack(spacing: 12) {
                Avatar(initial: thread.person.initial, tint: Color(hex: thread.person.tint.a), size: 48, photo: thread.person.photo)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(thread.person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(ChatTime.short(thread.updatedAt)).textStyle(theme.type.footnote).foregroundStyle(unread ? c.pri : c.mut)
                    }
                    HStack {
                        Text(typing ? "typing…" : last).textStyle(theme.type.label).fontWeight(unread ? .semibold : .regular)
                            .foregroundStyle(typing ? c.ok : unread ? c.fg : c.mut).lineLimit(1)
                        Spacer(minLength: 4)
                        if unread {
                            Text(thread.unread > 99 ? "99+" : "\(thread.unread)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(c.pfg).padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                                .background(Capsule().fill(c.pri))
                                .accessibilityLabel("\(thread.unread) unread")
                        }
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func answer(_ interest: Interest, _ work: @escaping () async -> Void) {
        busy = interest.id
        Task { await work(); busy = nil }
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .listRowBackground(Color.clear)
    }

    private func row(_ person: Creator, _ summary: String) -> some View {
        let c = theme.colors
        return Button { path.append(.profile(person)) } label: {
            HStack(spacing: 12) {
                Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 48, photo: person.photo)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                        if person.isVerified {
                            Image(.verified).font(.system(size: 14)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                        }
                    }
                    Text(person.isVerified ? summary : tr("Not verified · ") + summary)
                        .textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
                }
                Spacer(minLength: 0)
                FormChevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
