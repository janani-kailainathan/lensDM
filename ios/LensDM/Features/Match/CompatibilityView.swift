import SwiftUI

/// How a real person fits: the score of the first system the user chose, and a
/// row for each system, which opens its details. `MatchSheet` is the same for
/// sample data.
struct CompatibilityView: View {
    let creator: Creator
    let compatibility: Compatibility
    /// Age, city and job. Loaded if nil.
    var summary: String? = nil
    /// Set where the profile isn't open already.
    var onProfile: (() -> Void)? = nil
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var loadedSummary: String?
    @State private var theirs = TheirChart.loading

    enum TheirChart { case loading, hidden, known(MyChart) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let main = compatibility.main { summaryCard(main) }
                    GroupedSection {
                        ForEach(compatibility.results) { result in
                            if result.isUnsupported {
                                row(result)
                            } else {
                                NavigationLink(value: result.system) { row(result) }.buttonStyle(.plain)
                            }
                        }
                    }
                    ForEach(compatibility.main?.warnings ?? [], id: \.self) { MatchWarning(text: $0) }
                    MatchDisclaimer()
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
            }
            .navigationDestination(for: HoroscopeSystem.self) { system in
                if let result = compatibility.results.first(where: { $0.system == system }) {
                    SystemFitDetail(result: result, creator: creator, theirs: theirs)
                }
            }
            .safeAreaBar(edge: .bottom) { footer }
            .navigationTitle("Compatibility")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.fraction(0.66), .large]) // room for every system
        .task { await load() }
    }

    private func load() async {
        guard let social = app.services.social, let id = creator.profileID else { return }
        async let person = summary == nil ? social.person(id).summary : nil
        do { theirs = try await social.chart(of: id).map(TheirChart.known) ?? .hidden } catch {} // the scores are here anyway
        loadedSummary = try? await person
    }

    // MARK: Summary

    private func summaryCard(_ main: Compatibility.Result) -> some View {
        let c = theme.colors, color = main.verdict.color(c)
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(c.fill, lineWidth: 8)
                Circle().trim(from: 0, to: main.fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: -2) {
                    Text(main.points).font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundStyle(c.fg)
                    Text(verbatim: "/\(Int(main.maxScore))").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(c.mut)
                }
            }
            .frame(width: 80, height: 80)
            .padding(4)
            .accessibilityElement()
            .accessibilityLabel("\(main.system.name), \(main.scoreText)" as String)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    HStack(spacing: -6) {
                        Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 24, photo: app.me.photos.first?.url)
                            .overlay(Circle().stroke(c.card, lineWidth: 2))
                        Avatar(initial: creator.initial, tint: Color(hex: creator.tint.a), size: 24, photo: creator.photo)
                            .overlay(Circle().stroke(c.card, lineWidth: 2))
                    }
                    .accessibilityHidden(true)
                    Text("You & \(creator.firstName)").textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(main.verdict.label)
                        .textStyle(theme.type.footnote).fontWeight(.semibold)
                        .foregroundStyle(color)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(color.opacity(0.16)))
                    Text(main.system.name).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1)
                }
                if let line = summary ?? loadedSummary, !line.isEmpty {
                    Text(line).textStyle(theme.type.footnote).foregroundStyle(c.mut).lineLimit(1)
                }
                if case let .known(chart) = theirs {
                    let mine = app.myChart.tamil(for: main.system), other = chart.tamil(for: main.system)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(.star).font(.system(size: 12)).foregroundStyle(c.gold).accessibilityHidden(true)
                        Text("\(tr(word: mine.nakshatram)) × \(tr(word: other.nakshatram)) · \(tr(word: mine.rasi.tamil)) × \(tr(word: other.rasi.tamil))" as String)
                            .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
        .animation(.easeOut(duration: 0.2), value: loadedSummary)
    }

    private func row(_ result: Compatibility.Result) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            SettingsIcon(systemName: result.system.symbol, tone: result.system.tone)
            if result.isUnsupported {
                VStack(alignment: .leading, spacing: 1) {
                    Text(result.system.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                    Text("This system can't compare the two of you.").textStyle(theme.type.footnote).foregroundStyle(c.mut)
                }
                Spacer(minLength: 0)
            } else {
                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(result.system.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                        Spacer()
                        Text(result.scoreText).textStyle(theme.type.bodyStrong).monospacedDigit().foregroundStyle(c.fg)
                    }
                    ProgressBar(fraction: result.fraction, tint: c.tone(result.system.tone))
                }
                Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(c.mut)
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let onProfile {
                Button("See profile", action: onProfile).buttonStyle(.ld(.tonal, size: .large, fullWidth: false))
            }
            RequestButton(creator: creator, size: .large) { dismiss() }
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
    }
}

/// In place of the scores while the user hasn't given their birth details.
struct AddBirthDetailsSheet: View {
    let creator: Creator
    /// Set where the profile isn't open already.
    var onProfile: (() -> Void)? = nil
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let c = theme.colors
        NavigationStack {
            ScrollView {
                Button(action: add) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().stroke(c.fill, style: StrokeStyle(lineWidth: 8, lineCap: .round, dash: [1, 14]))
                            Image(systemName: "plus").font(.system(size: 26, weight: .bold)).foregroundStyle(c.pri)
                        }
                        .frame(width: 80, height: 80)
                        .padding(4)
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                HStack(spacing: -6) {
                                    Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 24, photo: app.me.photos.first?.url)
                                        .overlay(Circle().stroke(c.card, lineWidth: 2))
                                    Avatar(initial: creator.initial, tint: Color(hex: creator.tint.a), size: 24, photo: creator.photo)
                                        .overlay(Circle().stroke(c.card, lineWidth: 2))
                                }
                                .accessibilityHidden(true)
                                Text("You & \(creator.firstName)").textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                            }
                            Text("Add your birth details to see match scores.")
                                .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaBar(edge: .bottom) {
                HStack(spacing: 10) {
                    if let onProfile {
                        Button("See profile", action: onProfile).buttonStyle(.ld(.tonal, size: .large, fullWidth: false))
                    }
                    Button("Add birth details", action: add).buttonStyle(.ld(.primary, size: .large))
                }
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
            }
            .navigationTitle("Compatibility")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.height(306)])
    }

    /// The form is on the Horoscope tab.
    private func add() {
        dismiss()
        app.openMyChart()
    }
}

/// One system: the score, both people's side of it, and every factor.
private struct SystemFitDetail: View {
    let result: Compatibility.Result
    let creator: Creator
    let theirs: CompatibilityView.TheirChart
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors, system = result.system
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: system.symbol)
                        .font(.system(size: 26))
                        .foregroundStyle(c.onTone(system.tone))
                        .frame(width: 48, height: 48)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.tone(system.tone)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.scoreText).font(.system(size: 34, weight: .bold)).monospacedDigit().foregroundStyle(c.fg)
                        Text(result.verdict.label).textStyle(theme.type.label).foregroundStyle(result.verdict.color(c))
                    }
                }
                ForEach(result.warnings, id: \.self) { MatchWarning(text: $0) }
                switch theirs {
                case .loading: EmptyView()
                case .hidden:
                    Text("\(creator.firstName)'s stars and numbers are private.")
                        .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                case let .known(chart):
                    HStack(spacing: 10) {
                        side(tr("You"), app.myChart)
                        side(creator.firstName, chart)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if !result.factors.isEmpty {
                    GroupedSection(header: tr("All \(result.factors.count) poruthams"), uppercaseHeader: false) {
                        ForEach(result.factors) { factor in row(factor) }
                    }
                }
                MatchDisclaimer()
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
        }
        .navigationTitle(system.name)
        .navigationBarTitleDisplayMode(.inline)
        .background(c.bg.ignoresSafeArea())
    }

    private func side(_ who: String, _ chart: MyChart) -> some View {
        let c = theme.colors
        let (value, detail): (String, String) = switch result.system {
        case .numerology: ("\(chart.lifePath)", Numerology.trait(chart.lifePath))
        case .astrology: (tr(word: chart.western.sun.english), tr("Moon") + " · " + tr(word: chart.western.moon.english))
        default: (tr(word: chart.tamil(for: result.system).nakshatram), tr(word: chart.tamil(for: result.system).rasi.tamil))
        }
        return VStack(spacing: 6) {
            Text(who).textStyle(theme.type.badge).foregroundStyle(c.mut).lineLimit(1)
            Text(value).font(.system(size: result.system == .numerology ? 40 : 20, weight: .bold)).foregroundStyle(c.pri)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(detail).textStyle(theme.type.footnote).foregroundStyle(c.mut).multilineTextAlignment(.center)
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
        .accessibilityElement(children: .combine)
    }

    private func row(_ factor: Compatibility.Factor) -> some View {
        let c = theme.colors
        let (label, symbol, color): (String, String, Color) = switch factor.grade {
        case .good: (tr("Match"), "checkmark.circle.fill", c.ok)
        case .medium: (tr("Partly"), "circle.lefthalf.filled", c.mut)
        case .none: (tr("No match"), "xmark.circle.fill", c.warn)
        }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(factor.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                Text(factor.meaning).textStyle(theme.type.footnote).foregroundStyle(c.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Label(label, systemImage: symbol).textStyle(theme.type.labelStrong).foregroundStyle(color)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// What families usually want settled first.
private struct MatchWarning: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(c.gold)
            Text(text).textStyle(theme.type.footnote).fontWeight(.semibold).foregroundStyle(c.fg)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
        .accessibilityElement(children: .combine)
    }
}

private struct MatchDisclaimer: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Text("A guide from your birth details, not a final word.")
            .textStyle(theme.type.caption).fontWeight(.regular)
            .foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

extension Compatibility.Verdict {
    func color(_ c: Palette) -> Color {
        switch self {
        case .good: c.ok
        case .fair: c.pri
        case .weak, .consult: c.warn
        }
    }
}

extension HoroscopeSystem {
    var symbol: String {
        switch self {
        case .porondam, .vakya: "sun.max.fill"
        case .thirukanitham: "building.columns.fill"
        case .astrology: "moon.stars.fill"
        case .numerology: "number"
        }
    }
    var tone: Tone {
        switch self {
        case .porondam, .vakya: .gold
        case .thirukanitham: .brand
        case .astrology: .neutral
        case .numerology: .verified
        }
    }
}

private extension MyChart {
    /// Vakya and Thirukanitham can put the Moon in different stars.
    func tamil(for system: HoroscopeSystem) -> TamilChart { system == .vakya ? vakya ?? tamil : tamil }
}
