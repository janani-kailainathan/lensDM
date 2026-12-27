import SwiftUI

/// Settings › Blocked accounts.
struct BlockedPeopleView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var people: [LiveSocialService.BlockedPerson]?
    @State private var problem: String?

    var body: some View {
        let c = theme.colors
        FormPage {
            if let people, !people.isEmpty {
                GroupedSection(footer: tr("After unblocking, you can see each other again. They are not told.")) {
                    ForEach(people) { person in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(person.firstName).textStyle(theme.type.body).foregroundStyle(c.fg)
                                Text("@\(person.handle)").textStyle(theme.type.label).foregroundStyle(c.mut)
                            }
                            Spacer()
                            Button("Unblock") { Task { await unblock(person) } }
                                .buttonStyle(.ld(.tonal, size: .compact, fullWidth: false))
                                .accessibilityLabel("Unblock @\(person.handle)")
                        }
                    }
                }
            } else if people != nil {
                note(tr("You haven't blocked anyone."))
            } else if let problem {
                note(problem)
                GroupedSection { Button("Try again") { Task { await load() } } }
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .pageHeader(tr("Blocked accounts"))
        .task { await load() }
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
    }

    private func load() async {
        problem = nil
        do {
            people = try await app.services.social?.blocked() ?? []
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func unblock(_ person: LiveSocialService.BlockedPerson) async {
        do {
            try await app.services.social?.unblock(person.id)
            withAnimation { people?.removeAll { $0.id == person.id } }
            await app.feed.refresh() // their posts are back
        } catch {
            app.showError(error)
        }
    }
}
