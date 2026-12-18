import SwiftUI

/// Compatibility between the user and one person: a summary with a row for
/// each scored system (porondam, thirukanitham, numerology), each opening the
/// full breakdown.
struct MatchSheet: View {
    let creator: Creator
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let c = theme.colors
        NavigationStack {
            Group {
                if let report = app.feed.report(for: creator) {
                    ScrollView {
                        VStack(spacing: 14) {
                            summaryCard(report)
                            GroupedSection {
                                ForEach(systems(report), id: \.system) { row in
                                    NavigationLink(value: row.system) { systemRow(row) }
                                        .buttonStyle(.plain)
                                }
                            }
                            if report.rajjuFails {
                                HStack(spacing: 10) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 18)).foregroundStyle(c.gold)
                                    Text("\(Text("Rajju isn't matched.").fontWeight(.semibold).foregroundStyle(c.fg)) Families often check this with an astrologer.")
                                        .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                            }
                            disclaimer
                        }
                        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
                    }
                    .navigationDestination(for: MatchSystem.self) { system in
                        MatchSystemDetail(system: system, report: report, creator: creator)
                    }
                    .safeAreaInset(edge: .bottom) { footer }
                } else {
                    ContentUnavailableView("No chart yet", systemImage: Icon.horoscope.rawValue,
                                           description: Text("\(creator.firstName) hasn't shared birth details."))
                }
            }
            .navigationTitle("Compatibility")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
            .background(c.bg.ignoresSafeArea())
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Summary

    private func summaryCard(_ r: MatchReport) -> some View {
        let c = theme.colors
        let verdict = verdictColor(r.percent)
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(c.fill, lineWidth: 8)
                Circle().trim(from: 0, to: CGFloat(r.percent) / 100)
                    .stroke(verdict, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(r.percent)").font(.system(size: 26, weight: .bold)).monospacedDigit()
                    Text("%").font(.system(size: 15, weight: .bold))
                }
                .foregroundStyle(c.fg)
            }
            .frame(width: 80, height: 80)
            .padding(4)
            .accessibilityElement()
            .accessibilityLabel("\(r.percent) percent")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    HStack(spacing: -6) {
                        Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 24)
                            .overlay(Circle().stroke(c.card, lineWidth: 2))
                        Avatar(initial: creator.initial, tint: Color(hex: creator.tint.a), size: 24)
                            .overlay(Circle().stroke(c.card, lineWidth: 2))
                    }
                    .accessibilityHidden(true)
                    Text("You & \(creator.firstName)").textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                }
                Text(r.label)
                    .textStyle(theme.type.footnote).fontWeight(.semibold)
                    .foregroundStyle(verdict)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(verdict.opacity(0.16)))
                Text(r.facts.summary).textStyle(theme.type.footnote).foregroundStyle(c.mut)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(.star).font(.system(size: 12)).foregroundStyle(c.gold)
                    Text("\(app.myChart.star) × \(r.facts.star) · \(app.myChart.rasi) × \(r.facts.rasi)")
                        .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
    }

    private func verdictColor(_ percent: Int) -> Color {
        let c = theme.colors
        return switch percent {
        case 85...: c.ok
        case 75...: c.pri
        case 65...: c.warn  // moderate match
        default: c.mut
        }
    }

    // MARK: Systems

    struct SystemRow {
        let system: MatchSystem
        let value: String
        let fraction: Double
    }

    /// The scored systems the user picked (all three if none).
    private func systems(_ r: MatchReport) -> [SystemRow] {
        let picked = MatchSystem.allCases.filter { app.horoscope.systems.contains($0.horoscopeSystem) }
        return (picked.isEmpty ? MatchSystem.allCases : picked).map { system in
            switch system {
            case .porondam: SystemRow(system: system, value: "\(r.porondamTotal)/20", fraction: Double(r.porondamTotal) / 20)
            case .thirukanitham: SystemRow(system: system, value: "\(r.poruthamTotal)/10", fraction: Double(r.poruthamTotal) / 10)
            case .numerology: SystemRow(system: system, value: "\(r.numerologyScore)/10", fraction: Double(r.numerologyScore) / 10)
            }
        }
    }

    private func systemRow(_ row: SystemRow) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            SettingsIcon(systemName: row.system.symbol, tone: row.system.tone)
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.system.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                    Spacer()
                    Text(row.value).textStyle(theme.type.bodyStrong).monospacedDigit().foregroundStyle(c.fg)
                }
                ProgressBar(fraction: row.fraction, tint: c.tone(row.system.tone))
            }
            Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(c.mut)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows every factor")
    }

    private var disclaimer: some View {
        Text("A guide from your birth details, not a final word.")
            .textStyle(theme.type.caption).fontWeight(.regular)
            .foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Astrologer") { app.showToast("Astrologer chat is not built yet") }
                .buttonStyle(.ld(.tonal, fullWidth: false))
            InterestButton(creator: creator)
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
    }
}

/// Send interest / Interest sent / Accept interest / Message.
struct InterestButton: View {
    let creator: Creator
    @Environment(AppModel.self) private var app

    var body: some View {
        let state = app.interestState(with: creator)
        let (label, icon, prominent): (String, Icon, Bool) = switch state {
        case .none: ("Send interest", .favorite, true)
        case .sent: ("Interest sent", .check, false)
        case .received: ("Accept interest", .favorite, true)
        case .accepted: ("Message", .chatBubble, true)
        }
        Button { app.interestAction(creator) } label: {
            HStack(spacing: 6) {
                Image(icon).font(.system(size: 17))
                Text(label)
            }
        }
        .buttonStyle(.ld(prominent ? .primary : .tonal))
        .animation(.easeOut(duration: 0.2), value: label)
    }
}

/// The systems a match is scored in.
enum MatchSystem: String, CaseIterable, Hashable {
    case porondam, thirukanitham, numerology

    var name: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .porondam: "sun.max.fill"
        case .thirukanitham: "building.columns.fill"
        case .numerology: "number"
        }
    }
    var tone: Tone {
        switch self {
        case .porondam: .gold
        case .thirukanitham: .brand
        case .numerology: .verified
        }
    }
    var horoscopeSystem: HoroscopeSystem {
        switch self {
        case .porondam: .porondam
        case .thirukanitham: .thirukanitham
        case .numerology: .numerology
        }
    }
}

/// Every factor in one system.
private struct MatchSystemDetail: View {
    let system: MatchSystem
    let report: MatchReport
    let creator: Creator
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: system.symbol)
                        .font(.system(size: 26))
                        .foregroundStyle(c.onTone(system.tone))
                        .frame(width: 48, height: 48)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.tone(system.tone)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(score).font(.system(size: 34, weight: .bold)).monospacedDigit().foregroundStyle(c.fg)
                        Text(subtitle).textStyle(theme.type.label).foregroundStyle(c.mut)
                    }
                }
                switch system {
                case .porondam:
                    GroupedSection(header: "All 10 factors") {
                        ForEach(report.porondam, id: \.factor) { f in
                            factorRow(f.factor) {
                                HStack(spacing: 4) {
                                    ForEach(0..<2, id: \.self) { i in
                                        Circle().fill(f.points > i ? c.pri : c.fill).frame(width: 10, height: 10)
                                    }
                                }
                                .accessibilityHidden(true)
                                Text("\(f.points)/2")
                                    .textStyle(theme.type.labelStrong).monospacedDigit()
                                    .foregroundStyle(f.points < 2 ? c.warn : c.fg)
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                    }
                case .thirukanitham:
                    GroupedSection(header: "All 10 factors") {
                        ForEach(report.porutham, id: \.factor) { f in
                            factorRow(f.factor) {
                                Label(f.matched ? "Match" : "No match",
                                      systemImage: f.matched ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .textStyle(theme.type.labelStrong)
                                    .foregroundStyle(f.matched ? c.ok : c.warn)
                            }
                        }
                    }
                case .numerology:
                    HStack(spacing: 10) {
                        numberCard("You", report.myLifePath)
                        numberCard(creator.firstName, report.theirLifePath)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(report.numerologyLabel).textStyle(theme.type.h3).foregroundStyle(c.fg)
                        Text(report.numerologyText).textStyle(theme.type.label).foregroundStyle(c.mut)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                }
                Text("A guide from your birth details, not a final word.")
                    .textStyle(theme.type.caption).fontWeight(.regular)
                    .foregroundStyle(c.mut)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
        }
        .navigationTitle(system.name)
        .navigationBarTitleDisplayMode(.inline)
        .background(c.bg.ignoresSafeArea())
    }

    private var score: String {
        switch system {
        case .porondam: "\(report.porondamTotal)/20"
        case .thirukanitham: "\(report.poruthamTotal)/10"
        case .numerology: "\(report.numerologyScore)/10"
        }
    }

    private var subtitle: String {
        switch system {
        case .porondam:
            let weak = report.porondam.filter { $0.points < 2 }.count
            return weak == 0 ? "Every factor matches" : "\(weak) weaker factor\(weak == 1 ? "" : "s")"
        case .thirukanitham:
            let missed = report.porutham.filter { !$0.matched }.count
            return missed == 0 ? "All 10 checks match" : "\(missed) check\(missed == 1 ? "" : "s") not matched"
        case .numerology:
            return "Life paths \(report.myLifePath) and \(report.theirLifePath)"
        }
    }

    private func factorRow<Trailing: View>(_ f: MatchReport.Factor, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(f.name).textStyle(theme.type.body).foregroundStyle(theme.colors.fg)
                Text(f.meaning).textStyle(theme.type.footnote).foregroundStyle(theme.colors.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func numberCard(_ who: String, _ n: Int) -> some View {
        let c = theme.colors
        return VStack(spacing: 6) {
            Text(who).textStyle(theme.type.badge).foregroundStyle(c.mut)
            Text("\(n)").font(.system(size: 40, weight: .bold)).foregroundStyle(c.pri)
            Text(Numerology.trait(n)).textStyle(theme.type.footnote).foregroundStyle(c.mut)
        }
        .padding(.vertical, 16).padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
    }
}
