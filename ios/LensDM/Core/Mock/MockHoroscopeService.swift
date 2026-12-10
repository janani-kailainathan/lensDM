import Foundation

/// Readings and nakath from the Claude Design prototype. Times are for
/// Colombo; the backend will work them out per location.
struct MockHoroscopeService: HoroscopeService {
    private struct Reading { let text: String; let r: [Int]; let num: Int; let colour: (String, UInt32); let dir: String; let subha: Int }

    private static let days: [Reading] = [
        Reading(text: "Venus favours honest conversation today. A message you have been putting off lands better than you expect, so send it before evening.",
                r: [4, 3, 4, 3], num: 6, colour: ("White", 0xF2F2F7), dir: "East", subha: 585),
        Reading(text: "A calm, practical day. Good for answering messages you left unread and planning a family visit. Avoid rushing a decision before noon.",
                r: [3, 4, 4, 3], num: 3, colour: ("Green", 0x30D158), dir: "West", subha: 615),
        Reading(text: "Conversations flow easily. Someone you matched with recently is thinking about you; a short voice note goes a long way.",
                r: [5, 3, 4, 3], num: 8, colour: ("Pink", 0xFF375F), dir: "North", subha: 555),
        Reading(text: "Keep it light. Share a video rather than a long message, and leave serious family talks for the weekend.",
                r: [3, 3, 3, 4], num: 5, colour: ("Blue", 0x0A84FF), dir: "South", subha: 645),
        Reading(text: "A strong day for first meetings. Choose a public, familiar place and bring a family member if that feels right.",
                r: [5, 4, 4, 3], num: 1, colour: ("Gold", 0xFF9F0A), dir: "East", subha: 585),
        Reading(text: "Rest and reflect. Update your profile or horoscope details; small changes help the right matches find you.",
                r: [3, 3, 5, 3], num: 7, colour: ("White", 0xF2F2F7), dir: "North-east", subha: 600),
        Reading(text: "Family opinions carry weight today. Listen first, then share what matters to you, gently and clearly.",
                r: [4, 3, 4, 4], num: 2, colour: ("Silver", 0xC7C7CC), dir: "South-east", subha: 570),
    ]

    private static let week = Reading(
        text: "A steady week. Family opinions matter more than usual around Wednesday; listen first. The weekend is good for meeting someone new in person.",
        r: [4, 4, 3, 3], num: 2, colour: ("Blue", 0x0A84FF), dir: "North", subha: 615)

    private static let month = Reading(
        text: "Jupiter moves into your house of partnership mid-month. Introductions made now tend to last. Keep big money decisions until after the 20th.",
        r: [5, 3, 4, 4], num: 9, colour: ("Green", 0x30D158), dir: "North-east", subha: 555)

    func forecast(_ period: ForecastPeriod, day: Int, chart: MyChart) async throws -> Forecast {
        let r: Reading = switch period {
        case .day: Self.days[day % Self.days.count]
        case .week: Self.week
        case .month: Self.month
        }
        let date = Calendar.current.date(byAdding: .day, value: period == .day ? day : 0, to: .now) ?? .now
        return Forecast(text: r.text, love: r.r[0], career: r.r[1], health: r.r[2], money: r.r[3],
                        luckyNumber: r.num, luckyColour: r.colour.0, luckyColourHex: r.colour.1, direction: r.dir,
                        nakath: nakath(on: date, subha: r.subha))
    }

    func goodDays(from date: Date) async throws -> [GoodDay] {
        let cal = Calendar.current
        var days: [GoodDay] = []
        for i in 1..<30 where days.count < 4 {
            guard let d = cal.date(byAdding: .day, value: i, to: cal.startOfDay(for: date)) else { continue }
            let c = cal.dateComponents([.year, .month, .day, .weekday], from: d)
            if c.year == 2026, c.month == 12, c.day == 23 {
                days.append(GoodDay(date: d, title: "Unduvap Poya", note: "Avoid starting new things", isWarning: true))
            } else if let w = c.weekday, [2, 4, 5].contains(w) {
                let title = w == 5 ? "Good for a first meeting" : w == 4 ? "Good for a family visit" : "Good for sending interest"
                days.append(GoodDay(date: d, title: title, note: "Auspicious after " + Self.clock(w == 2 ? 555 : w == 4 ? 615 : 585),
                                    isWarning: false))
            }
        }
        return days
    }

    private func nakath(on date: Date, subha: Int) -> [NakathTime] {
        let wd = Calendar.current.component(.weekday, from: date) - 1
        let rahu = [7, 1, 6, 4, 5, 3, 2][wd], yama = [4, 3, 2, 1, 0, 6, 5][wd], guli = [6, 5, 4, 3, 2, 1, 0][wd]
        func slot(_ k: Int) -> String { Self.range(360 + k * 90, 450 + k * 90) }
        return [
            NakathTime(label: "Sunrise", time: "6:12 AM", kind: .neutral, symbol: "sunrise.fill", tint: 0xFF9F0A),
            NakathTime(label: "Subha muhurtha", note: "Good for calls and first messages", time: Self.range(subha, subha + 48),
                       kind: .good, symbol: "sparkles", tint: 0x30D158),
            NakathTime(label: "Rahu kalaya", note: "Avoid starting new things", time: slot(rahu), kind: .avoid,
                       symbol: "nosign", tint: 0xFF453A),
            NakathTime(label: "Yamagandam", time: slot(yama), kind: .neutral, symbol: "hourglass.bottomhalf.filled", tint: 0x8E8E93),
            NakathTime(label: "Gulika kalaya", time: slot(guli), kind: .neutral, symbol: "circle.lefthalf.filled", tint: 0x5E5CE6),
            NakathTime(label: "Sunset", time: "5:56 PM", kind: .neutral, symbol: "sunset.fill", tint: 0xFF6B35),
        ]
    }

    /// Minutes after midnight as "9:45".
    private static func clock(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return "\(h > 12 ? h - 12 : h):" + String(format: "%02d", m) + (h >= 12 ? " PM" : " AM")
    }

    private static func range(_ a: Int, _ b: Int) -> String {
        func hm(_ x: Int) -> String { let h = x / 60; return "\(h > 12 ? h - 12 : h):" + String(format: "%02d", x % 60) }
        return hm(a) + "–" + hm(b) + (b / 60 >= 12 ? " PM" : " AM")
    }
}
