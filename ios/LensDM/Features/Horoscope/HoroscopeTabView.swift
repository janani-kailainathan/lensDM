import SwiftUI

/// The Horoscope tab: the daily reading and nakath, matches ranked by
/// compatibility, and the user's own chart. Real accounts have no Forecast
/// until there are real readings.
struct HoroscopeTabView: View {
    enum Page: Hashable { case forecast, matches, chart }

    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme
    /// Nil until the tab opens: then Matches, or My chart while it is empty.
    @State private var chosenPage: Page?
    @State private var matchFor: Creator?
    @State private var path: [Route] = []
    @State private var fits = BestFitsModel()
    @State private var fitFor: BestFit?

    enum Route: Hashable { case profile(Creator), post(Post) }

    private var page: Page { chosenPage ?? (!app.isLive ? .forecast : app.hasChart ? .matches : .chart) }

    var body: some View {
        let c = theme.colors
        let top = path.last // read here, or the pages below would see an old path
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    pagePicker
                    switch page {
                    case .forecast: ForecastPage()
                    case .matches where app.isLive:
                        BestFitsPage(model: fits, open: { fitFor = $0 }, addBirthDetails: { chosenPage = .chart })
                    case .matches: MatchesPage { matchFor = $0 }
                    case .chart:
                        MyHoroscopeForm()
                            .padding(.horizontal, 16)
                            .padding(.top, 20)
                            .padding(.bottom, 8)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable(isEnabled: app.isLive) {
                if page == .matches && app.hasChart { await fits.load(app.services.social, by: app.chosenSystems.first) }
            }
            .tabTitle(tr("Horoscope"))
            .background(c.bg.ignoresSafeArea())
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .profile(creator):
                    ProfileView(subject: .creator(creator), onPost: { path.append(.post($0)) },
                                isTopmost: top == .profile(creator))
                case let .post(post): PostPage(post: post).hidesTabBar()
                }
            }
        }
        .sheet(item: $fitFor) { fit in
            CompatibilityView(creator: fit.person, compatibility: app.chosen(fit.compatibility), summary: fit.summary) {
                fitFor = nil
                path.append(.profile(fit.person))
            }
            .sheetThemed(themeStore.theme).toastHost()
        }
        .sheet(item: $matchFor) { creator in
            MatchSheet(creator: creator).sheetThemed(themeStore.theme).toastHost()
        }
        .onAppear {
            if app.debugJump == .mehoroscope {
                app.debugJump = nil
                chosenPage = .chart
            }
            // Stays when the chart appears or goes.
            if chosenPage == nil { chosenPage = page }
        }
        .onChange(of: app.showsMyChart, initial: true) { _, shows in
            guard shows else { return }
            app.showsMyChart = false
            chosenPage = .chart
            path = []
        }
    }

    private var pagePicker: some View {
        let count = app.isLive ? 0 : app.horoscopeMatches.count
        return Picker("Horoscope view", selection: Binding { page } set: { chosenPage = $0 }) {
            if !app.isLive { Text("Forecast").tag(Page.forecast) }
            Text(count > 0 ? "Matches \(count)" : "Matches").tag(Page.matches)
            Text("My chart").tag(Page.chart)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }
}

private extension View {
    /// Changing `isEnabled` would rebuild the view.
    @ViewBuilder
    func refreshable(isEnabled: Bool, _ action: @escaping @Sendable @MainActor () async -> Void) -> some View {
        if isEnabled { refreshable { await action() } } else { self }
    }
}

extension AppModel {
    /// People who fit the user's preferences, best match first.
    var horoscopeMatches: [(creator: Creator, report: MatchReport)] {
        var seen = Set<String>()
        return feed.posts.map(\.creator)
            .filter { seen.insert($0.handle).inserted }
            .compactMap { c in feed.report(for: c).map { (c, $0) } }
            .sorted { $0.report.percent > $1.report.percent }
    }
}

// MARK: - Forecast

private struct ForecastPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var period: ForecastPeriod = .day
    @State private var day = 0
    @State private var forecast: Forecast?
    @State private var goodDays: [GoodDay] = []

    private var sign: ZodiacSign {
        ZodiacSign.allCases.first { $0.sinhala == app.myChart.rasi } ?? .taurus
    }

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(calendarTitle).textStyle(theme.type.h2).foregroundStyle(c.fg)
                    Spacer()
                    Picker("Reading period", selection: $period) {
                        ForEach(ForecastPeriod.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                if period != .month { dayStrip }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 14)

            if let f = forecast {
                reading(f).padding(.horizontal, 16)
                lucky(f).padding(.horizontal, 16).padding(.top, 10)
                GroupedSection(header: period == .day && day > 0 ? "Nakath for \(dayLabel(day))" : "Today's nakath",
                               separatorInset: 58) {
                    ForEach(f.nakath) { nakathRow($0) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 22)
            }
            if !goodDays.isEmpty {
                GroupedSection(header: "Good days ahead", separatorInset: 72) {
                    ForEach(goodDays) { goodDayRow($0) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 22)
            }
            Text("Readings are for guidance only. Times are for Colombo and shift a little by location.")
                .textStyle(theme.type.footnote)
                .foregroundStyle(c.mut)
                .padding(.horizontal, 32)
                .padding(.top, 8)
        }
        .task(id: [period.rawValue, String(day), app.myChart.rasi]) { await load() }
    }

    private func load() async {
        forecast = try? await app.services.horoscope.forecast(period, day: period == .day ? day : 0, chart: app.myChart)
        if goodDays.isEmpty { goodDays = (try? await app.services.horoscope.goodDays(from: .now)) ?? [] }
    }

    // MARK: Calendar

    private var calendarTitle: String {
        switch period {
        case .month: Date.now.formatted(.dateTime.month(.wide).year())
        case .week: "This week"
        case .day: day == 0 ? "Today" : day == 1 ? "Tomorrow" : dayLabel(day)
        }
    }

    private func date(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: .now)) ?? .now
    }

    private func dayLabel(_ offset: Int) -> String {
        date(offset).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private var dayStrip: some View {
        let c = theme.colors
        let weekMode = period == .week
        return HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                let d = date(i)
                let on = !weekMode && day == i
                let weekday = Calendar.current.component(.weekday, from: d)
                let poya = goodDays.contains { $0.isWarning && Calendar.current.isDate($0.date, inSameDayAs: d) }
                let good = [2, 4, 5].contains(weekday)
                Button {
                    withAnimation(.snappy(duration: 0.2)) { period = .day; day = i }
                } label: {
                    VStack(spacing: 3) {
                        Text(i == 0 ? "Today" : d.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.system(size: 11, weight: .semibold))
                            .textCase(.uppercase)
                            .opacity(0.75)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(d.formatted(.dateTime.day()))
                            .font(.system(size: 19, weight: on || i == 0 ? .bold : .medium))
                            .monospacedDigit()
                        Circle()
                            .fill(poya ? c.err : good ? (on ? c.pfg : c.ok) : .clear)
                            .frame(width: 4, height: 4)
                    }
                    .foregroundStyle(on ? c.pfg : weekMode ? c.onPriContainer : i == 0 ? c.pri : c.fg)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? c.pri : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((i == 0 ? "Today, " : "") + dayLabel(i) + (good ? ", good day" : ""))
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(weekMode ? c.priContainer : c.card))
    }

    // MARK: Reading

    private func reading(_ f: Forecast) -> some View {
        let c = theme.colors
        let subtitle = switch period {
        case .day: "\(app.myChart.star) nakshatra · \(date(day).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))"
        case .week: "\(app.myChart.star) nakshatra · \(dayLabel(0)) – \(dayLabel(6))"
        case .month: "\(app.myChart.star) nakshatra · \(Date.now.formatted(.dateTime.month(.abbreviated).year()))"
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(sign.glyph)
                    .font(.system(size: 26))
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(c.goldContainer))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(sign.sinhala) · \(sign.english)").font(.system(size: 20, weight: .semibold)).foregroundStyle(c.fg)
                    Text(subtitle).textStyle(theme.type.label).foregroundStyle(c.mut)
                }
            }
            Text(f.text).textStyle(theme.type.bodyLarge).foregroundStyle(c.fg)
            Grid(horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow {
                    rating("Love", "heart.fill", c.pri, f.love)
                    rating("Career", "briefcase.fill", c.gold, f.career)
                }
                GridRow {
                    rating("Health", "waveform.path.ecg", c.ok, f.health)
                    rating("Money", "banknote.fill", c.warn, f.money)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(c.card))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your reading")
    }

    private func rating(_ label: String, _ symbol: String, _ tint: Color, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(label)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            .textStyle(theme.type.label)
            .foregroundStyle(theme.colors.mut)
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { j in
                    Capsule().fill(j < value ? tint : theme.colors.fill).frame(height: 4)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(label) \(value) out of 5")
    }

    private func lucky(_ f: Forecast) -> some View {
        HStack(spacing: 10) {
            luckyCard("Number") { Text("\(f.luckyNumber)") }
            luckyCard("Colour") {
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: f.luckyColourHex)).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
                    Text(f.luckyColour)
                }
            }
            luckyCard("Direction") { Text(f.direction) }
        }
    }

    private func luckyCard<V: View>(_ label: String, @ViewBuilder value: () -> V) -> some View {
        let c = theme.colors
        return VStack(alignment: .leading, spacing: 6) {
            Text(label).textStyle(theme.type.footnote).foregroundStyle(c.mut)
            value()
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(c.fg)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.card))
        .accessibilityElement(children: .combine)
    }

    private func nakathRow(_ n: NakathTime) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            SettingsIcon(systemName: n.symbol, tone: n.tone)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(n.label).textStyle(theme.type.body).foregroundStyle(c.fg).lineLimit(1)
                    Spacer(minLength: 10)
                    Text(n.time)
                        .textStyle(theme.type.body)
                        .monospacedDigit()
                        .foregroundStyle(n.kind == .good ? c.ok : n.kind == .avoid ? c.err : c.mut)
                        .fixedSize()
                }
                if let note = n.note {
                    Text(note).textStyle(theme.type.footnote).foregroundStyle(c.mut)
                }
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func goodDayRow(_ d: GoodDay) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(d.date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: 11, weight: .semibold)).textCase(.uppercase)
                    .foregroundStyle(d.isWarning ? c.err : c.pri)
                Text(d.date.formatted(.dateTime.day()))
                    .font(.system(size: 22)).monospacedDigit()
                    .foregroundStyle(c.fg)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(d.title).textStyle(theme.type.body).foregroundStyle(c.fg)
                Text(d.note).textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

extension ZodiacSign {
    /// The zodiac glyph as emoji (♉️).
    var glyph: String {
        ["♈", "♉", "♊", "♋", "♌", "♍", "♎", "♏", "♐", "♑", "♒", "♓"][rawValue] + "\u{FE0F}"
    }
}

// MARK: - Matches

private struct MatchesPage: View {
    let open: (Creator) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let people = app.horoscopeMatches
        VStack(alignment: .leading, spacing: 0) {
            if people.isEmpty {
                ContentUnavailableView("No matches yet", systemImage: "cloud.moon",
                                       description: Text("Add your birth details in My chart to see who you match with."))
                    .padding(.top, 40)
            } else {
                ForEach(Array(people.enumerated()), id: \.element.creator.handle) { i, item in
                    Button { open(item.creator) } label: { row(item.creator, item.report, last: i == people.count - 1) }
                        .buttonStyle(.plain)
                }
                Text("\(app.me.seeking.rawValue)s who fit your preferences, best match first. Scores use your \(app.myChart.star) star and life path \(app.myChart.lifePath).")
                    .textStyle(theme.type.footnote)
                    .foregroundStyle(c.mut)
                    .padding(.horizontal, 32)
                    .padding(.top, 10)
            }
        }
        .padding(.top, 4)
    }

    private func row(_ creator: Creator, _ r: MatchReport, last: Bool) -> some View {
        let c = theme.colors
        let strong = r.percent >= 75
        let first = r.facts.isTamil
            ? "Thirukanitham \(r.poruthamTotal)/10 · Porondam \(r.porondamTotal)/20"
            : "Porondam \(r.porondamTotal)/20 · Thirukanitham \(r.poruthamTotal)/10"
        return HStack(spacing: 0) {
            Avatar(initial: creator.initial, tint: Color(hex: creator.tint.a), size: 52)
                .frame(width: 84)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(creator.name).textStyle(theme.type.h3).foregroundStyle(c.fg).lineLimit(1)
                    Text(r.facts.summary).textStyle(theme.type.label).foregroundStyle(c.mut).lineLimit(1)
                    Text("\(first) · Numbers \(r.myLifePath) & \(r.theirLifePath)")
                        .textStyle(theme.type.footnote).monospacedDigit()
                        .foregroundStyle(c.mut).lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(r.percent)%")
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(strong ? c.ok : c.fg)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Capsule().fill(strong ? c.okbg : c.fill))
                    Text(r.label.replacingOccurrences(of: " match", with: ""))
                        .textStyle(theme.type.footnote).foregroundStyle(c.mut)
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
        .accessibilityLabel("\(creator.name), \(r.percent) percent, \(r.label)")
    }
}
