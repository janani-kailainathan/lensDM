import SwiftUI

/// Someone in a list of a real account, which opens their profile.
struct PersonRow: View {
    let person: Creator
    /// Age, city and job.
    let summary: String
    let open: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Button(action: open) {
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

/// An interest to answer.
struct InterestAnswerRow: View {
    let interest: Interest
    let open: () -> Void
    @Environment(AppModel.self) private var app
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PersonRow(person: interest.person, summary: interest.note, open: open)
            HStack(spacing: 10) {
                Button("Decline") { answer { await app.declineRequest(interest) } }
                    .buttonStyle(.ld(.tonal, size: .compact))
                    .accessibilityLabel("Decline \(interest.person.firstName)")
                Button("Accept") { answer { await app.acceptRequest(interest) } }
                    .buttonStyle(.ld(.primary, size: .compact))
                    .accessibilityLabel("Accept \(interest.person.firstName)")
            }
            .disabled(busy)
        }
        .padding(.vertical, 4)
    }

    private func answer(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
