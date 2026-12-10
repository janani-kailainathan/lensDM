import Foundation

/// How far ahead a horoscope reading looks.
enum ForecastPeriod: String, CaseIterable, Identifiable, Sendable {
    case day, week, month
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// A reading for the user's moon sign (Horoscope › Forecast).
struct Forecast: Hashable, Sendable {
    var text: String
    /// Love, career, health and money, each 1–5.
    var love: Int, career: Int, health: Int, money: Int
    var luckyNumber: Int
    var luckyColour: String
    /// The lucky colour as 0xRRGGBB, for its swatch.
    var luckyColourHex: UInt32
    var direction: String
    /// Today's nakath (auspicious and inauspicious times).
    var nakath: [NakathTime]
}

/// One auspicious or inauspicious time of the day.
struct NakathTime: Hashable, Sendable, Identifiable {
    enum Kind: Sendable { case neutral, good, avoid }
    var id: String { label }
    var label: String
    var note: String?
    var time: String
    var kind: Kind
    /// SF Symbol and tile colour for the row.
    var symbol: String
    var tint: UInt32
}

/// An upcoming day worth knowing about (Horoscope › Good days ahead).
struct GoodDay: Hashable, Sendable, Identifiable {
    var id: Date { date }
    var date: Date
    var title: String
    var note: String
    /// Poya and other days to avoid starting new things.
    var isWarning: Bool
}
