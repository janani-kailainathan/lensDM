import SwiftUI

/// The generated chart for one horoscope system, as shown in Me › Horoscope.
struct HoroscopeSection: View {
    let system: HoroscopeSystem
    let chart: MyChart
    let horoscope: Horoscope
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch system {
            case .porondam: if let p = chart.porondam { porondam(p) }
            case .vakya: if let v = chart.vakya { tamil(v, tr("Vakya · Tamil")) }
            case .thirukanitham: tamil(chart.tamil, tr("Thirukanitham · Tamil"))
            case .astrology: astrology
            case .numerology: numerology
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Systems

    @ViewBuilder
    private func porondam(_ p: PorondamChart) -> some View {
        SectionHeading(title: "Porondam · Sinhala", trailing: "20-factor chart", trailingGold: true)
        FactTiles(facts: [("Nakath", p.nakath), ("Lagnam", p.lagna.sinhala), ("Ganaya", p.ganaya)])
        ChartCard(title: "Lagna kendara", meta: birthMeta) {
            SquareChart(chart: p.chart, centre: .init(icon: .horoscope, title: "Rashi chart", detail: birthDate)) { sign in
                sign == p.chart.ascendant ? "Lag" : "\(sign.rawValue + 1)"
            }
            AttributePairs(pairs: p.attributes)
        }
    }

    @ViewBuilder
    private func tamil(_ t: TamilChart, _ title: String) -> some View {
        SectionHeading(title: title, trailing: tr("Rasi & navamsam"))
        FactTiles(facts: [(tr("Nakshatram"), "\(tr(word: t.nakshatram)) · \(t.padam)"), (tr("Rasi"), t.rasi.tamil), (tr("Dosham"), t.dosham)])
        ChartCard(title: tr("Rasi & navamsam"), meta: t.dasa ?? tr("Lagnam \(tr(word: t.rasiChart.ascendant.tamil))"), metaMono: false) {
            labelled(tr("Rasi chart (D1)")) {
                SquareChart(chart: t.rasiChart, centre: .init(title: tr("Rasi"), detail: t.rasi.tamil)) { sign in
                    sign == t.rasiChart.ascendant ? tr("Lag") : tr(word: sign.tamilShort)
                }
            }
            labelled(tr("Navamsam chart (D9)")) {
                SquareChart(chart: t.navamsam, centre: .init(title: tr("Navamsam"), detail: t.navamsam.ascendant.tamil)) { sign in
                    sign == t.navamsam.ascendant ? tr("Lag") : tr(word: sign.tamilShort)
                }
            }
        }
    }

    @ViewBuilder
    private var astrology: some View {
        let w = chart.western
        SectionHeading(title: tr("Astrology · English"), trailing: tr("Western natal"))
        FactTiles(facts: [(tr("Sun"), w.sun.english), (tr("Moon"), w.moon.english), (tr("Rising"), w.rising.english)])
        ChartCard(title: tr("Natal houses"), meta: tr("Whole sign · \(element(w.sun))")) {
            SquareChart(chart: w.chart, centre: .init(icon: .sparkles, title: tr("Natal wheel"), detail: tr("\(tr(word: w.rising.english)) rising"))) { sign in
                let house = w.chart.ascendant.house(of: sign)
                return house == 1 ? tr("1 · Asc") : "\(house) · \(tr(word: sign.englishShort))"
            }
            AttributePairs(pairs: w.attributes)
        }
    }

    @ViewBuilder
    private var numerology: some View {
        let n = chart.numerology
        let c = theme.colors
        SectionHeading(title: tr("Numerology"), trailing: tr("Pythagorean"))
        FactTiles(facts: [(tr("Life path"), "\(n.lifePath)"), (tr("Destiny"), "\(n.destiny)"), (tr("Soul urge"), "\(n.soulUrge)")])
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.title).textStyle(theme.type.labelStrong).foregroundStyle(c.fg)
                Text("Best match numbers: \(n.bestMatches.map(String.init).joined(separator: ", "))")
                    .textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(.sparkles).font(.system(size: 20)).foregroundStyle(c.gold).accessibilityHidden(true)
        }
        .padding(12)
        .cardBackground()
        .accessibilityElement(children: .combine)
    }

    // MARK: Helpers

    private var birthDate: String {
        horoscope.dateOfBirth.text(.dateTime.day().month(.abbreviated).year())
    }

    private var birthMeta: String {
        let place = horoscope.placeOfBirth.trimmingCharacters(in: .whitespaces)
        let time = horoscope.timeOfBirth.text(time: .shortened)
        return place.isEmpty ? time : "\(place) · \(time)"
    }

    private func element(_ sign: ZodiacSign) -> String {
        tr(word: ["Fire", "Earth", "Air", "Water"][sign.rawValue % 4])
    }

    private func labelled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).textStyle(theme.type.badge).foregroundStyle(theme.colors.mut)
            content()
        }
    }
}

// MARK: - Pieces

/// "PORONDAM · SINHALA ……… 20-factor chart" over a hairline.
private struct SectionHeading: View {
    let title: String
    let trailing: String
    var trailingGold = false
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).textStyle(theme.type.badge).foregroundStyle(c.mut)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            Text(trailing).textStyle(theme.type.caption).foregroundStyle(trailingGold ? c.goldForText : c.mut)
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(c.bd).frame(height: 1) }
    }
}

/// Three key facts side by side, the values in the brand serif.
private struct FactTiles: View {
    let facts: [(String, String)]
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let c = theme.colors
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(facts, id: \.0) { key, value in
                VStack(spacing: 4) {
                    Text(key).textStyle(theme.type.badge).foregroundStyle(c.mut)
                    Text(tr(word: value)).textStyle(theme.type.fact)
                        .foregroundStyle(value == "None" ? c.fg : c.goldForText)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 12).padding(.horizontal, 8)
                .cardBackground()
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A card with a title row, holding a chart and its details.
private struct ChartCard<Content: View>: View {
    let title: String
    let meta: String
    var metaMono = true
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { heading; Spacer(minLength: 8); metaText }
                VStack(alignment: .leading, spacing: 2) { heading; metaText }
            }
            content
        }
        .padding(12)
        .cardBackground()
    }

    private var heading: some View {
        Text(title).textStyle(theme.type.labelStrong).foregroundStyle(theme.colors.fg)
    }

    private var metaText: some View {
        Text(meta).textStyle(metaMono ? theme.type.mono : theme.type.caption)
            .foregroundStyle(theme.colors.mut).monospacedDigit()
    }
}

/// Two columns of "Yoni  Sarpa" pairs.
private struct AttributePairs: View {
    let pairs: [(name: String, value: String)]
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let c = theme.colors
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicType.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(pairs, id: \.name) { pair in
                HStack(spacing: 6) {
                    Text(tr(word: pair.name)).textStyle(theme.type.label).foregroundStyle(c.mut)
                    Spacer(minLength: 4)
                    Text(tr(word: pair.value)).textStyle(theme.type.labelStrong).foregroundStyle(c.fg)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous).fill(c.bg))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Square chart

/// A horoscope chart in the square South Indian layout: twelve boxes round
/// the edge, one per sign in a fixed place (Pisces top left, then
/// clockwise), and a title in the middle. The ascendant's box is tinted.
struct SquareChart: View {
    struct Centre {
        var icon: Icon? = nil
        let title: String
        let detail: String
    }

    let chart: SignChart
    let centre: Centre
    /// The small label at the top of each box.
    let label: (ZodiacSign) -> String
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let shape = RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous)
        SquareChartLayout {
            ForEach(SquareChartLayout.order, id: \.self) { sign in
                cell(sign)
            }
            VStack(spacing: 4) {
                if let icon = centre.icon {
                    Image(icon).font(.system(size: 18)).foregroundStyle(c.gold)
                }
                Text(centre.title).textStyle(theme.type.badge).foregroundStyle(c.mut)
                Text(tr(word: centre.detail)).textStyle(theme.type.mono).foregroundStyle(c.fg)
            }
            .multilineTextAlignment(.center)
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(c.card)
            .overlay(Rectangle().strokeBorder(c.bd, lineWidth: 0.5))
            .accessibilityElement(children: .combine)
        }
        .background(c.bg)
        .clipShape(shape)
        .overlay(shape.strokeBorder(c.bd, lineWidth: 1))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
    }

    private func cell(_ sign: ZodiacSign) -> some View {
        let c = theme.colors
        let isAscendant = sign == chart.ascendant
        let planets = chart.planets(in: sign).map { tr(word: $0) }
        return VStack(alignment: .leading, spacing: 4) {
            Text(label(sign)).textStyle(theme.type.caption)
                .foregroundStyle(isAscendant ? c.onGoldContainer : c.mut)
                .monospacedDigit()
            Spacer(minLength: 0)
            Text(planets.isEmpty ? "—" : planets.joined(separator: " · "))
                .textStyle(theme.type.mono)
                .foregroundStyle(planets.isEmpty ? c.mut : c.fg)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(isAscendant ? c.goldContainer : .clear)
        .overlay(Rectangle().strokeBorder(c.bd, lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr(word: sign.english) + (isAscendant ? tr(", ascendant") : ""))
        .accessibilityValue(planets.isEmpty ? tr("Empty") : planets.joined(separator: ", "))
    }
}

/// Places twelve sign boxes round a 4×4 grid, then the centre view across
/// the middle 2×2. Every box is as tall as the tallest one, and at least 56.
private struct SquareChartLayout: Layout {
    /// Signs in subview order.
    static let order = ZodiacSign.allCases

    /// Column and row of each sign's box.
    private static func place(_ sign: ZodiacSign) -> (Int, Int) {
        switch sign {
        case .pisces: (0, 0)
        case .aries: (1, 0)
        case .taurus: (2, 0)
        case .gemini: (3, 0)
        case .cancer: (3, 1)
        case .leo: (3, 2)
        case .virgo: (3, 3)
        case .libra: (2, 3)
        case .scorpio: (1, 3)
        case .sagittarius: (0, 3)
        case .capricorn: (0, 2)
        case .aquarius: (0, 1)
        }
    }

    private func cellHeight(width: CGFloat, subviews: Subviews) -> CGFloat {
        let proposal = ProposedViewSize(width: width / 4, height: nil)
        return subviews.prefix(12).reduce(56) { max($0, $1.sizeThatFits(proposal).height) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: cellHeight(width: width, subviews: subviews) * 4)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = bounds.width / 4
        let h = cellHeight(width: bounds.width, subviews: subviews)
        for (index, sign) in Self.order.enumerated() where index < subviews.count {
            let (col, row) = Self.place(sign)
            subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(col) * w, y: bounds.minY + CGFloat(row) * h),
                                  proposal: ProposedViewSize(width: w, height: h))
        }
        if subviews.count > 12 {
            subviews[12].place(at: CGPoint(x: bounds.minX + w, y: bounds.minY + h),
                               proposal: ProposedViewSize(width: w * 2, height: h * 2))
        }
    }
}

extension View {
    /// White card with a hairline border, as used across Me › Horoscope.
    func cardBackground() -> some View {
        modifier(CardBackground())
    }
}

private struct CardBackground: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.metrics.radiusL, style: .continuous)
        content
            .background(shape.fill(theme.colors.card))
            .overlay(shape.strokeBorder(theme.colors.bd, lineWidth: 1))
    }
}
