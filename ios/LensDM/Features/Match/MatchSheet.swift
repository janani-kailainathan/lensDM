import SwiftUI

/// Porondam, porutham and numerology between the user and one person.
struct MatchSheet: View {
    let creator: Creator
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    private enum Section: Hashable { case porondam, porutham, numerology }
    @State private var section: Section = .porondam
    @State private var showAllFactors = false

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            SheetHeader(title: "You & \(creator.firstName)")
            if let report = app.feed.report(for: creator) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        summary(report)
                        if report.rajjuFails {
                            HStack(alignment: .top, spacing: 10) {
                                Image(.error).font(.system(size: 18)).foregroundStyle(c.gold)
                                Text("Rajju isn't matched. Families often check this with an astrologer before going further.")
                                    .textStyle(theme.type.body).foregroundStyle(c.fg)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.pop))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
                        }
                        sectionTabs(report)
                        switch section {
                        case .porondam: porondamList(report)
                        case .porutham: poruthamList(report)
                        case .numerology: numerology(report)
                        }
                        Text("Worked out from the birth details each of you shared. A guide for you and your family, not a final word.")
                            .textStyle(theme.type.body)
                            .foregroundStyle(c.mut)
                    }
                    .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 16)
                }
                footer
                    .onAppear { section = report.facts.isTamil ? .porutham : .porondam }
            } else {
                ContentUnavailableView("No chart yet", systemImage: Icon.horoscope.rawValue,
                                       description: Text("\(creator.firstName) hasn't shared birth details."))
                    .foregroundStyle(c.mut)
            }
        }
        .ldSheet(height: 690)
    }

    private func summary(_ r: MatchReport) -> some View {
        let c = theme.colors
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            MatchRing(fraction: Double(r.percent) / 100, size: 92, thickness: 7, hole: c.card) {
                VStack(spacing: 2) {
                    Text("\(r.percent)%").textStyle(theme.type.bigStat).monospacedDigit().foregroundStyle(c.fg)
                    Text("overall").textStyle(theme.type.badge).foregroundStyle(c.mut)
                }
                .dynamicTypeSize(...DynamicTypeSize.large)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(r.label).textStyle(theme.type.verdict).foregroundStyle(c.fg)
                HStack(spacing: 6) {
                    Image(.star).font(.system(size: 13)).foregroundStyle(c.gold)
                    Text("\(app.myChart.star) × \(r.facts.star) · \(app.myChart.rasi) × \(r.facts.rasi)")
                        .textStyle(theme.type.label).foregroundStyle(c.fg)
                }
                Text("\(r.facts.summary) · \(r.facts.community)")
                    .textStyle(theme.type.label).foregroundStyle(c.mut)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func sectionTabs(_ r: MatchReport) -> some View {
        let c = theme.colors
        let tabs: [(Section, String, String)] = [
            (.porondam, "Porondam", "\(r.porondamTotal)/20"),
            (.porutham, "Porutham", "\(r.poruthamTotal)/10"),
            (.numerology, "Numerology", "\(r.myLifePath) & \(r.theirLifePath)"),
        ]
        return HStack(spacing: 0) {
            ForEach(tabs, id: \.0) { key, label, score in
                let on = section == key
                Button { section = key; showAllFactors = false } label: {
                    VStack(spacing: 4) {
                        Text(label).textStyle(theme.type.labelStrong).foregroundStyle(on ? c.fg : c.mut)
                        Text(score).textStyle(theme.type.label).monospacedDigit().foregroundStyle(c.mut)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? c.pop : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.bg))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func factorRow<Trailing: View>(_ f: MatchReport.Factor, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).textStyle(theme.type.bodyMedium).foregroundStyle(theme.colors.fg)
                Text(f.meaning).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.colors.bd).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    /// Leads with the total and the factors that fell short; all ten behind
    /// "See all".
    private func porondamList(_ r: MatchReport) -> some View {
        let c = theme.colors
        let weaker = r.porondam.filter { $0.points < 2 }
        let shown = showAllFactors ? r.porondam : weaker
        return VStack(alignment: .leading, spacing: 0) {
            factorSummary(title: "\(r.porondamTotal) of 20 points",
                          detail: weaker.isEmpty ? "Every factor scores in full."
                                                 : "\(10 - weaker.count) of 10 factors in full. Weaker:")
            ForEach(shown, id: \.factor.name) { item in
                factorRow(item.factor) {
                    HStack(spacing: 4) {
                        Circle().fill(item.points >= 1 ? c.pri : c.bd).frame(width: 10, height: 10)
                        Circle().fill(item.points >= 2 ? c.pri : c.bd).frame(width: 10, height: 10)
                    }
                    .accessibilityHidden(true)
                    Text("\(item.points)/2").textStyle(theme.type.labelStrong).monospacedDigit()
                        .foregroundStyle(c.fg).frame(width: 30, alignment: .trailing)
                }
            }
            seeAllButton
        }
    }

    private func poruthamList(_ r: MatchReport) -> some View {
        let c = theme.colors
        let missed = r.porutham.filter { !$0.matched }
        let shown = showAllFactors ? r.porutham : missed
        return VStack(alignment: .leading, spacing: 0) {
            factorSummary(title: "\(r.poruthamTotal) of 10 matched",
                          detail: missed.isEmpty ? "Every porutham matched." : "Not matched:")
            ForEach(shown, id: \.factor.name) { item in
                factorRow(item.factor) {
                    HStack(spacing: 4) {
                        Image(item.matched ? .checkCircle : .cancelCircle).font(.system(size: 17))
                        Text(item.matched ? "Match" : "No match").textStyle(theme.type.label)
                    }
                    .foregroundStyle(item.matched ? c.ok : c.gold)
                }
            }
            seeAllButton
        }
    }

    private func factorSummary(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).textStyle(theme.type.bodyStrong).monospacedDigit().foregroundStyle(theme.colors.fg)
            Text(detail).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
        }
        .padding(.bottom, 6)
    }

    private var seeAllButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showAllFactors.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(showAllFactors ? "Show less" : "See all 10")
                Image(showAllFactors ? .expandMore : .chevronRight).font(.system(size: 12, weight: .semibold))
                    .rotationEffect(.degrees(showAllFactors ? 180 : 0))
            }
            .textStyle(theme.type.labelStrong)
            .foregroundStyle(theme.colors.pri)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private func numerology(_ r: MatchReport) -> some View {
        let c = theme.colors
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                ForEach([("You", r.myLifePath), (creator.firstName, r.theirLifePath)], id: \.0) { who, n in
                    VStack(spacing: 6) {
                        Text(who).textStyle(theme.type.badge).foregroundStyle(c.mut)
                        Text("\(n)").textStyle(theme.type.bigNumber).foregroundStyle(c.gold)
                        Text("Life path · \(Numerology.trait(n))").textStyle(theme.type.label).foregroundStyle(c.mut)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.bg))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(r.numerologyLabel)
                    Spacer()
                    Text("\(r.numerologyScore)/10").monospacedDigit()
                }
                .textStyle(theme.type.bodyMedium)
                .foregroundStyle(c.fg)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(c.pop)
                        Capsule().fill(c.pri).frame(width: g.size.width * Double(r.numerologyScore) / 10)
                    }
                }
                .frame(height: 8)
                Text(r.numerologyText).textStyle(theme.type.body).foregroundStyle(c.fg)
            }
        }
    }

    private var footer: some View {
        let c = theme.colors
        let sent = app.hasSentInterest(creator)
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button("Ask an astrologer") { app.showToast("Astrologer chat is not built yet") }
                .buttonStyle(.ld(.tonal, fullWidth: false))
            Button { app.toggleInterest(creator) } label: {
                HStack(spacing: 6) {
                    Image(sent ? .check : .favorite).font(.system(size: 17))
                    Text(sent ? "Interest sent" : "Send interest")
                }

            }
            .buttonStyle(.ld(sent ? .tonal : .primary))
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 12)
        .overlay(alignment: .top) { Rectangle().fill(c.bd).frame(height: 1) }
    }
}
