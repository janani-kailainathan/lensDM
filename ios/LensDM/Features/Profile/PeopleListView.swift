import SwiftUI

/// Opened from the numbers on the user's own profile: Interested in me, My
/// interests and Matches.
struct PeopleListView: View {
    enum Kind: Hashable, CaseIterable {
        case interestedInMe, myInterests, matches
        var title: String {
            switch self {
            case .interestedInMe: tr("Interested in me")
            case .myInterests: tr("My interests")
            case .matches: tr("Matches")
            }
        }
    }

    @State var kind: Kind
    var openProfile: ((Creator) -> Void)? = nil

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var query = ""

    private struct Person: Identifiable {
        var id: String { handle }
        let handle: String
        let name: String
        let initial: String
        let tint: Color
        let verified: Bool
        let creator: Creator?
    }

    var body: some View {
        let c = theme.colors
        let rows = filtered
        List {
            Section {
                Picker("List", selection: $kind) {
                    ForEach(tabs, id: \.0) { k, label in Text(label).tag(k) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: kind) { query = "" }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                if rows.isEmpty {
                    Text(emptyText)
                        .textStyle(theme.type.body).foregroundStyle(c.mut)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(rows, id: \.person.id) { row in
                    HStack(spacing: 12) {
                        Button { open(row.person) } label: {
                            HStack(spacing: 12) {
                                Avatar(initial: row.person.initial, tint: row.person.tint, size: 44)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text("@\(row.person.handle)").font(.system(size: 15, weight: .semibold)).foregroundStyle(c.fg).lineLimit(1)
                                        if row.person.verified {
                                            Image(.verified).font(.system(size: 14)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                                        }
                                    }
                                    Text(row.sub).textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        row.trailing
                    }
                    .listRowBackground(c.bg)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 56 }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(c.bg.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .pageHeader("@\(app.me.handle)")
        .hidesTabBar()
        .animation(.easeOut(duration: 0.2), value: app.inbox.interests)
    }

    // MARK: Data

    private var tabs: [(Kind, String)] {
        Kind.allCases.map { ($0, $0.title) }
    }

    private struct Row {
        let person: Person
        let sub: String
        let trailing: AnyView
    }

    private var filtered: [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return rows.filter { q.isEmpty || "\($0.person.name) @\(Username.typed($0.person.handle))".lowercased().contains(q) }
    }

    private var rows: [Row] {
        switch kind {
        case .interestedInMe:
            return app.inbox.pendingInterests.map { i in
                let p = person(i.person)
                return Row(person: p, sub: "Sent you an interest" + percent(i.person), trailing: AnyView(HStack(spacing: 8) {
                    Button {
                        Task { await app.inbox.respond(to: i, accept: false) }
                        app.showToast("Declined. \(i.person.firstName) won't be told.")
                    } label: {
                        Image(.close).font(.system(size: 13, weight: .bold)).foregroundStyle(theme.colors.mut)
                            .frame(width: 32, height: 32).background(Circle().fill(theme.colors.fill))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Decline \(i.person.name)")
                    pill("Accept", prominent: true) { Task { _ = await app.accept(i) } }
                }))
            }
        case .myInterests:
            return app.inbox.sentPending.map { i in
                let p = person(i.person)
                return Row(person: p, sub: "You sent an interest" + percent(i.person),
                           trailing: AnyView(pill("Sent", prominent: false) { app.showToast("Waiting for \(i.person.firstName)") }))
            }
        case .matches:
            return app.inbox.acceptedInterests.map { i in
                Row(person: person(i.person), sub: "Matched" + percent(i.person),
                    trailing: AnyView(pill("Message", prominent: true) { app.openChat(with: i.person) }))
            }
        }
    }

    private func person(_ c: Creator) -> Person {
        Person(handle: c.handle, name: c.name, initial: c.initial, tint: Color(hex: c.tint.a), verified: c.isVerified, creator: c)
    }

    private func percent(_ c: Creator) -> String {
        app.feed.report(for: c).map { " · \($0.percent)% match" } ?? ""
    }

    private var emptyText: String {
        if !query.isEmpty { return "No results for “\(query)”" }
        switch kind {
        case .interestedInMe: return "No one has sent you an interest yet."
        case .myInterests: return "Send an interest from someone's profile or the feed."
        case .matches: return "When you both say yes, you'll see each other here."
        }
    }

    private func open(_ p: Person) {
        guard let c = p.creator else { return }
        openProfile?(c)
    }

    private func pill(_ label: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(prominent ? theme.colors.pfg : theme.colors.fg)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(prominent ? theme.colors.pri : theme.colors.fill))
            .buttonStyle(.plain)
            .fixedSize()
    }
}
