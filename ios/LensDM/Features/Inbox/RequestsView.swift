import SwiftUI

/// The Inbox of a real account: requests to answer, matches, and requests
/// still waiting for an answer.
struct RequestsView: View {
    enum Route: Hashable { case profile(Creator), post(Post) }

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var path: [Route] = []
    /// The request being answered.
    @State private var busy: String?

    var body: some View {
        let c = theme.colors, inbox = app.inbox
        let top = path.last // read here, or the pages below would see an old path
        NavigationStack(path: $path) {
            FormPage {
                if inbox.isLoading {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                } else if let problem = inbox.problem {
                    note(problem)
                    GroupedSection { Button("Try again") { Task { await inbox.load() } } }
                } else if inbox.interests.isEmpty && inbox.matches.isEmpty {
                    note("When someone sends you an interest, or accepts yours, you'll see it here.")
                }
                if !inbox.pendingInterests.isEmpty {
                    GroupedSection(header: "Interested in you", uppercaseHeader: false) {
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
                if !inbox.matches.isEmpty {
                    GroupedSection(header: "Matches", uppercaseHeader: false) {
                        ForEach(inbox.matches) { row($0.person, $0.summary) }
                    }
                }
                if !inbox.sentPending.isEmpty {
                    GroupedSection(header: "Waiting for an answer", uppercaseHeader: false) {
                        ForEach(inbox.sentPending) { row($0.person, $0.note) }
                    }
                }
            }
            .refreshable { await inbox.load() }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Inbox")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .profile(creator):
                    ProfileView(subject: .creator(creator), onPost: { path.append(.post($0)) },
                                isTopmost: top == .profile(creator))
                case let .post(post): PostPage(post: post).hidesTabBar()
                }
            }
            .task { await inbox.load() }
        }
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
                    Text(person.isVerified ? summary : "Not verified · " + summary)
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
