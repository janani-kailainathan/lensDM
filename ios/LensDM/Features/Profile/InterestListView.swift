import SwiftUI

/// The people behind the numbers on the user's own profile, for a real
/// account. `PeopleListView` is the one for sample data.
struct InterestListView: View {
    let kind: PeopleListView.Kind
    let openPerson: (Creator) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let inbox = app.inbox
        FormPage {
            if inbox.isLoading {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if let problem = inbox.problem {
                note(problem)
                GroupedSection { Button("Try again") { Task { await inbox.load() } } }
            } else {
                switch kind {
                case .interestedInMe:
                    if inbox.pendingInterests.isEmpty {
                        note(tr("No one has sent you an interest yet."))
                    } else {
                        GroupedSection {
                            ForEach(inbox.pendingInterests) { i in InterestAnswerRow(interest: i) { openPerson(i.person) } }
                        }
                    }
                case .myInterests:
                    if inbox.sentPending.isEmpty {
                        note(tr("Send an interest from someone's profile or the feed."))
                    } else {
                        GroupedSection {
                            ForEach(inbox.sentPending) { i in PersonRow(person: i.person, summary: i.note) { openPerson(i.person) } }
                        }
                    }
                case .matches:
                    if inbox.matches.isEmpty {
                        note(tr("When you both say yes, you'll see each other here."))
                    } else {
                        GroupedSection {
                            ForEach(inbox.matches) { m in PersonRow(person: m.person, summary: m.summary) { openPerson(m.person) } }
                        }
                    }
                }
            }
        }
        .refreshable { await inbox.load() }
        .pageHeader(kind.title)
        .hidesTabBar()
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .listRowBackground(Color.clear)
    }
}
