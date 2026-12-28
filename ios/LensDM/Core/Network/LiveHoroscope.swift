import Foundation

/// The horoscope as the server sends it, and how it becomes the app's charts.
nonisolated struct HoroscopeData: Decodable, Sendable {
    struct Birth: Decodable {
        let nameAtBirth, birthTime, birthPlace, timezone, visibleTo: String
        let latitude, longitude: Double
    }
    struct Position: Decodable {
        let planet: String? // not for the lagna
        let rasi, navamsa: Int
    }
    struct Dosha: Decodable { let sevvaiActive, rahuKetuDosha: Bool }
    struct Vedic: Decodable {
        let lagna: Position
        let grahas: [Position]
        let rasi, nakshatra, pada: Int
        let dosha: Dosha
    }
    struct Body: Decodable {
        let body: String
        let sign: Int
    }
    struct Western: Decodable {
        let ascendant: Body
        let bodies: [Body]
    }
    struct Numbers: Decodable { let lifePath, destiny, soulUrge: Int }
    struct Numerology: Decodable { let pythagorean: Numbers }
    struct Charts: Decodable {
        let vedicVakya, vedicThirukanitham: Vedic
        let western: Western
        let numerology: Numerology
    }

    let birth: Birth
    let dateOfBirth: String
    let charts: Charts
}

nonisolated struct HoroscopeInput: Encodable, Sendable {
    let nameAtBirth, birthTime, birthPlace, timezone, visibleTo: String
    let latitude, longitude: Double
}

extension HoroscopeInput {
    init(_ h: Horoscope) throws {
        guard h.timeIsSet, let place = h.birthPlace else { throw InputProblem(tr("Add your time and place of birth.")) }
        // The server's numerology counts A to Z.
        guard h.nameAtBirth.contains(where: { $0.isASCII && $0.isLetter }) else {
            throw InputProblem(tr("Write your name at birth in English letters."))
        }
        self.init(nameAtBirth: h.nameAtBirth, birthTime: ClockTime.text(h.timeOfBirth), birthPlace: place.name,
                  timezone: place.timezone, visibleTo: h.visibility == .verified ? "verified" : "matches",
                  latitude: place.latitude, longitude: place.longitude)
    }
}

extension HoroscopeData {
    func saved() throws -> SavedHoroscope {
        guard let born = CalendarDay.date(from: dateOfBirth), let time = ClockTime.date(from: birth.birthTime, on: born)
        else { throw APIError.unexpected }
        var h = Horoscope(nameAtBirth: birth.nameAtBirth, dateOfBirth: born, timeOfBirth: time, placeOfBirth: birth.birthPlace)
        h.birthPlace = BirthPlace(name: birth.birthPlace, timezone: birth.timezone,
                                  latitude: birth.latitude, longitude: birth.longitude)
        h.visibility = birth.visibleTo == "verified" ? .verified : .accepted
        return SavedHoroscope(details: h, chart: try charts.chart())
    }
}

extension HoroscopeData.Charts {
    func chart() throws -> MyChart {
        let thiru = try tamil(vedicThirukanitham), n = numerology.pythagorean
        return MyChart(star: thiru.nakshatram, rasi: thiru.rasi.sinhala, lifePath: n.lifePath, porondam: nil,
                       vakya: try tamil(vedicVakya), tamil: thiru, western: try natal(western),
                       numerology: NumerologyChart(lifePath: n.lifePath, destiny: n.destiny, soulUrge: n.soulUrge))
    }

    /// The server counts signs from 1.
    private func sign(_ n: Int) throws -> ZodiacSign {
        guard let s = ZodiacSign(rawValue: n - 1) else { throw APIError.unexpected }
        return s
    }

    /// Tamil names, like the signs. The server's are Sanskrit.
    private static let stars = [
        "Aswini", "Bharani", "Karthigai", "Rohini", "Mirugasirisham", "Thiruvathirai", "Punarpoosam", "Poosam", "Ayilyam",
        "Magam", "Pooram", "Uthiram", "Hastham", "Chithirai", "Swathi", "Visakam", "Anusham", "Kettai",
        "Moolam", "Pooradam", "Uthiradam", "Thiruvonam", "Avittam", "Sathayam", "Poorattathi", "Uthirattathi", "Revathi",
    ]

    private func tamil(_ v: HoroscopeData.Vedic) throws -> TamilChart {
        let short = ["SUN": "Su", "MOON": "Ch", "MARS": "Se", "MERCURY": "Bu", "JUPITER": "Gu",
                     "VENUS": "Sk", "SATURN": "Sa", "RAHU": "Ra", "KETU": "Ke"]
        var rasi: [ZodiacSign: [String]] = [:], navamsam: [ZodiacSign: [String]] = [:]
        for g in v.grahas {
            guard let name = g.planet.flatMap({ short[$0] }) else { throw APIError.unexpected }
            rasi[try sign(g.rasi), default: []].append(name)
            navamsam[try sign(g.navamsa), default: []].append(name)
        }
        let doshas = [v.dosha.sevvaiActive ? "Sevvai" : nil, v.dosha.rahuKetuDosha ? "Rahu-Ketu" : nil].compactMap { $0 }
        guard Self.stars.indices.contains(v.nakshatra - 1) else { throw APIError.unexpected }
        return TamilChart(nakshatram: Self.stars[v.nakshatra - 1], padam: v.pada, rasi: try sign(v.rasi),
                          dosham: doshas.isEmpty ? "None" : doshas.joined(separator: ", "),
                          rasiChart: SignChart(ascendant: try sign(v.lagna.rasi), planets: rasi),
                          navamsam: SignChart(ascendant: try sign(v.lagna.navamsa), planets: navamsam), dasa: nil)
    }

    private func natal(_ w: HoroscopeData.Western) throws -> WesternChart {
        var planets: [ZodiacSign: [String]] = [:], signs: [String: ZodiacSign] = [:]
        for b in w.bodies {
            let s = try sign(b.sign)
            signs[b.body] = s
            planets[s, default: []].append(String(b.body.capitalized.prefix(3)))
        }
        guard let sun = signs["SUN"], let moon = signs["MOON"], let venus = signs["VENUS"], let mars = signs["MARS"]
        else { throw APIError.unexpected }
        let rising = try sign(w.ascendant.sign)
        return WesternChart(sun: sun, moon: moon, rising: rising, chart: SignChart(ascendant: rising, planets: planets),
                            attributes: [("Venus", venus.english), ("Mars", mars.english),
                                         ("Element", ["Fire", "Earth", "Air", "Water"][sun.rawValue % 4]),
                                         ("Modality", ["Cardinal", "Fixed", "Mutable"][sun.rawValue % 3])])
    }
}
