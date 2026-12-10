import SwiftUI

/// Opened from the stats on a profile: Interested in me / My interests on the
/// user's own profile; Followers / Following on someone else's.
struct PeopleListView: View {
    enum Kind: Hashable { case interestedInMe, myInterests, followers, following }

    /// Whose list it is; nil for the user's own.
    let owner: Creator?
    @State var kind: Kind
    var openProfile: ((Creator) -> Void)? = nil

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var query = ""
    @State private var followed: [String: Bool] = [:]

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
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(tabs, id: \.0) { k, label in
                            Chip(label: label, isOn: kind == k) { kind = k; query = "" }
                        }
                    }
                }
                .scrollIndicators(.hidden)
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
                                        Text(row.person.handle).font(.system(size: 15, weight: .semibold)).foregroundStyle(c.fg).lineLimit(1)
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
        .navigationTitle("@\(owner?.handle ?? app.me.handle)")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.easeOut(duration: 0.2), value: app.inbox.interests)
    }

    // MARK: Data

    private var tabs: [(Kind, String)] {
        if let owner {
            return [(.followers, "\(Format.compact(owner.followers)) Followers"),
                    (.following, "\(Format.compact(owner.following)) Following")]
        }
        let inMe = interestedInMe.count, mine = myInterests.count
        return [(.interestedInMe, inMe > 0 ? "Interested in me \(inMe)" : "Interested in me"),
                (.myInterests, mine > 0 ? "My interests \(mine)" : "My interests")]
    }

    private var interestedInMe: [Interest] {
        app.inbox.interests.filter { $0.direction == .received && $0.status != .declined }
    }

    private var myInterests: [Interest] {
        app.inbox.interests.filter { $0.direction == .sent && $0.status != .declined }
    }

    private struct Row {
        let person: Person
        let sub: String
        let trailing: AnyView
    }

    private var filtered: [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return rows.filter { q.isEmpty || "\($0.person.name) \($0.person.handle)".lowercased().contains(q) }
    }

    private var rows: [Row] {
        switch kind {
        case .interestedInMe:
            return interestedInMe.map { i in
                let p = person(i.person)
                if i.status == .accepted {
                    return Row(person: p, sub: "You accepted · matched" + percent(i.person),
                               trailing: AnyView(pill("Message", prominent: true) { app.openChat(with: i.person) }))
                }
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
            return myInterests.map { i in
                let p = person(i.person)
                if i.status == .accepted {
                    return Row(person: p, sub: "Accepted your interest" + percent(i.person),
                               trailing: AnyView(pill("Message", prominent: true) { app.openChat(with: i.person) }))
                }
                return Row(person: p, sub: "You sent an interest" + percent(i.person),
                           trailing: AnyView(pill("Sent", prominent: false) { app.showToast("Waiting for \(i.person.firstName)") }))
            }
        case .followers, .following:
            return followPeople.map { p in
                let on = isFollowing(p)
                let label = on ? "Following" : (owner == nil && kind == .followers ? "Follow back" : "Follow")
                return Row(person: p, sub: p.name, trailing: AnyView(pill(label, prominent: !on) { toggleFollow(p) }))
            }
        }
    }

    /// Everyone on the app the mock knows about, split between the two lists.
    private var followPeople: [Person] {
        var seen = Set<String>()
        let creators = app.feed.posts.map(\.creator).filter { seen.insert($0.handle).inserted && $0.handle != owner?.handle }
        let others: [(String, String, UInt32, Bool)] = [
            ("ishara.p", "Ishara Perera", 0x1F3A4D, false), ("malith.g", "Malith Gunasekara", 0x2D3B1F, false),
            ("nadia.r", "Nadia Rahman", 0x4A2A1A, true), ("kasun.b", "Kasun Bandara", 0x1D2C4F, false),
            ("dinithi.h", "Dinithi Herath", 0x40213D, false), ("arjun.k", "Arjun Kumar", 0x2A3F3A, true),
            ("sachini.f", "Sachini Fernando", 0x4B3412, false), ("roshan.w", "Roshan Wijesinghe", 0x33264D, false),
        ]
        let all = creators.map(person) + others.map { h, n, t, v in
            Person(handle: h, name: n, initial: String(n.prefix(1)), tint: Color(hex: t), verified: v, creator: nil)
        }
        let seed = (owner?.handle ?? app.me.handle).count
        return all.enumerated().filter { i, _ in
            kind == .followers ? (i + seed) % 3 != 0 : (i + seed) % 2 == 0
        }.map(\.element)
    }

    private func person(_ c: Creator) -> Person {
        Person(handle: c.handle, name: c.name, initial: c.initial, tint: Color(hex: c.tint.a), verified: c.isVerified, creator: c)
    }

    private func percent(_ c: Creator) -> String {
        app.feed.report(for: c).map { " · \($0.percent)% match" } ?? ""
    }

    private func isFollowing(_ p: Person) -> Bool {
        if let f = followed[p.handle] { return f }
        if let c = p.creator { return app.isFollowing(c) }
        return owner == nil && kind == .following ? true : p.handle.count % 2 == 0
    }

    private func toggleFollow(_ p: Person) {
        Haptics.tap()
        let now = !isFollowing(p)
        followed[p.handle] = now
        if let c = p.creator, app.isFollowing(c) != now { app.toggleFollow(c) }
    }

    private var emptyText: String {
        if !query.isEmpty { return "No results for “\(query)”" }
        switch kind {
        case .interestedInMe: return "No one has sent you an interest yet."
        case .myInterests: return "Send an interest from someone's profile or the feed."
        default: return "No one here yet."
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
