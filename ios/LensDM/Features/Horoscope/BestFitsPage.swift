import SwiftUI

/// The people who fit a real account's preferences, best first.
@Observable
final class BestFitsModel {
    /// Nil until they are loaded.
    private(set) var people: [BestFit]?
    private(set) var problem: String?
    /// The system the list is ranked by.
    private(set) var system: HoroscopeSystem?

    /// Keeps the old list on show while it loads.
    func load(_ social: LiveSocialService?, by system: HoroscopeSystem?) async {
        guard let social, let system else { return }
        if system != self.system { (people, self.system) = (nil, system) }
        problem = nil
        do {
            let new = try await social.bestFits(by: system)
            if system == self.system { people = new }
        } catch is CancellationError { // the page went away; it asks again
        } catch {
            if system == self.system, !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

/// Matches in the Horoscope tab of a real account. `MatchesPage` is the one
/// for sample data.
struct BestFitsPage: View {
    let model: BestFitsModel
    let open: (BestFit) -> Void
    let addBirthDetails: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if app.isNonBeliever {
                message(tr("You chose Non-believer, so there are no horoscope matches."), button: tr("Change"), action: addBirthDetails)
            } else if !app.hasChart {
                message(tr("Add your birth details to see match scores."), button: tr("Add birth details"), action: addBirthDetails)
            } else if let people = model.people, !people.isEmpty {
                list(people)
            } else if let problem = model.problem {
                message(problem, button: tr("Try again")) { Task { await load() } }
            } else if model.people == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            } else {
                message(tr("No one who fits your match preferences has added birth details yet. You can change your preferences in Settings."))
            }
        }
        .task(id: app.hasChart ? app.chosenSystems.first : nil) { await load() }
    }

    private func load() async {
        if app.hasChart { await model.load(app.services.social, by: app.chosenSystems.first) }
    }

    private func list(_ people: [BestFit]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(people) { fit in
                Button { Haptics.tap(); open(fit) } label: { row(fit, last: fit.id == people.last?.id) }
                    .buttonStyle(.plain)
            }
            Text("People who fit your preferences, best match first. The scores are from \(model.system?.name ?? "").")
                .textStyle(theme.type.footnote)
                .foregroundStyle(theme.colors.mut)
                .padding(.horizontal, 32)
                .padding(.top, 10)
        }
        .padding(.top, 4)
    }

    private func row(_ fit: BestFit, last: Bool) -> some View {
        let c = theme.colors, person = fit.person
        let main = app.chosen(fit.compatibility).main
        return HStack(spacing: 0) {
            Avatar(initial: person.initial, tint: Color(hex: person.tint.a), size: 52, photo: person.photo)
                .frame(width: 84)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(person.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                        if person.isVerified {
                            Image(.verified).font(.system(size: 14)).foregroundStyle(c.pri).accessibilityLabel("Verified")
                        }
                    }
                    Text(person.isVerified ? fit.summary : tr("Not verified · ") + fit.summary)
                        .textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let main {
                    let good = main.verdict == .good
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(main.scoreText)
                            .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(good ? c.ok : c.fg)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Capsule().fill(good ? c.okbg : c.fill))
                        // Another system where the first one can't compare the two.
                        Text(main.system == model.system ? main.verdict.label : main.system.name)
                            .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                    }
                }
            }
            .padding(.vertical, 12)
            .padding(.trailing, 16)
            .overlay(alignment: .bottom) {
                if !last { Rectangle().fill(c.bd).frame(height: 0.5) }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func message(_ text: String, button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 16) {
            Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut).multilineTextAlignment(.center)
            if let button { Button(button, action: action).buttonStyle(.ld(.primary, fullWidth: false)) }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40)
        .padding(.top, 60)
    }
}
