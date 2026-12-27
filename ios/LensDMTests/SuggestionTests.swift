import XCTest
@testable import LensDM

/// The lists of towns, professions and education.
@MainActor
final class SuggestionTests: XCTestCase {
    func testListsAreCompleteAndDistinct() {
        for list in [Suggestion.towns, Suggestion.professions, Suggestion.education] {
            for part in [\Suggestion.name, \.sinhala, \.tamil] {
                XCTAssertEqual(Set(list.map { $0[keyPath: part] }).count, list.count, "two entries are the same")
            }
            for s in list {
                XCTAssertFalse(s.name.isEmpty || s.name.count > 60)
                XCTAssertTrue(s.sinhala.unicodeScalars.allSatisfy { !(0x0B80...0x0BFF).contains($0.value) }, "\(s.name): Tamil letters in Sinhala")
                XCTAssertTrue(s.sinhala.unicodeScalars.contains { (0x0D80...0x0DFF).contains($0.value) }, s.name)
                XCTAssertTrue(s.tamil.unicodeScalars.allSatisfy { !(0x0D80...0x0DFF).contains($0.value) }, "\(s.name): Sinhala letters in Tamil")
                XCTAssertTrue(s.tamil.unicodeScalars.contains { (0x0B80...0x0BFF).contains($0.value) }, s.name)
            }
        }
    }

    func testSearch() {
        let find = { (text: String) in Suggestion.search(text, in: Suggestion.towns).map(\.name) }
        XCTAssertEqual(find("kandy"), ["Kandy"])
        XCTAssertEqual(find("யாழ்"), ["Jaffna"])
        XCTAssertEqual(find("මහනුවර"), ["Kandy"])
        XCTAssertEqual(find("ga").prefix(3), ["Galle", "Gampaha", "Gampola"], "those that start with it come first")
        XCTAssertEqual(find("toronto"), [])
        XCTAssertEqual(find("").count, Suggestion.towns.count)
        XCTAssertEqual(Suggestion.exact("KANDY", in: Suggestion.towns)?.name, "Kandy")
        XCTAssertNil(Suggestion.exact("Kand", in: Suggestion.towns))
    }

    /// A height from the list must come back from the server as the same entry.
    func testHeights() throws {
        for inches in 48...84 {
            let text = "\(inches / 12)' \(inches % 12)\""
            XCTAssertEqual(Height.text(try XCTUnwrap(Height.centimetres(text))), text)
        }
    }

    func testBirthdays() {
        XCTAssertTrue(CalendarDay.text(CalendarDay.firstBirthday).hasSuffix("-01-01"))
        XCTAssertEqual(CalendarDay.age(CalendarDay.firstBirthday), 18)
        XCTAssertEqual(CalendarDay.age(CalendarDay.latestBirthday), 18)
        XCTAssertEqual(CalendarDay.age(CalendarDay.latestBirthday.addingTimeInterval(2 * 86400)), 17)
    }

    func testUsernames() {
        XCTAssertEqual(Username.start(from: " Amaya "), "amaya")
        XCTAssertEqual(Username.start(from: "அமலா"), "amala")
        for (name, start) in ["අමායා": "amaya", "කසුන්": "kasun", "නිලූක": "niluka", "ශ්‍රීමාලි": "shrimali", "චතුර": "chathura"] {
            XCTAssertEqual(Username.start(from: name), start)
        }
        XCTAssertEqual(Username.start(from: "Zoë-Anne"), "zoeanne")
        XCTAssertNil(Username.start(from: "✨"))
        XCTAssertEqual(Username.cleaned("Nila K"), "nila.k")
        XCTAssertEqual(Username.cleaned("amaya@lens!_1"), "amayalens_1")
        XCTAssertEqual(Username.cleaned(String(repeating: "a", count: 40)).count, 25)
        XCTAssertEqual(Username.cleaned("amaya.lens"), "amaya") // typed or pasted anyway
        XCTAssertEqual(Username.full("nila."), "nila.lens")
        XCTAssertEqual(Username.full("."), "")
        XCTAssertEqual(Username.typed("nila.k.lens"), "nila.k")
        XCTAssertEqual(Username.typed("old"), "old")
    }
}
