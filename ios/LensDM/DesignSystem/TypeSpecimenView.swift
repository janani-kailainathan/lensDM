import SwiftUI

/// Every text style, with Sinhala and Tamil samples, for checking the type
/// system on a device. Debug builds: `-ldScreen type`.
struct TypeSpecimenView: View {
    @Environment(\.theme) private var theme

    private var styles: [(String, TextStyle, String)] {
        let t = theme.type
        return [
            ("Display", t.display, "Meet your match"),
            ("Name", t.name, "Amaya Perera"),
            ("Name · Sinhala", t.name, "අමායා පෙරේරා"),
            ("Name · Tamil", t.name, "தரண்யா சிவா"),
            ("Verdict", t.verdict, "Strong match"),
            ("H1", t.h1, "Activity"),
            ("H1 · Sinhala", t.h1, "ක්‍රියාකාරකම්"),
            ("H2", t.h2, "Trending sounds"),
            ("H3", t.h3, "My horoscope"),
            ("Body Large", t.bodyLarge, "Home cooking from Kandy. A new family recipe every Sunday."),
            ("Body · Sinhala", t.body, "කන්දේ ගෙදර කෑම. හැම ඉරිදාවකම අලුත් පවුලේ වට්ටෝරුවක්."),
            ("Body · Tamil", t.body, "யாழ்ப்பாணத்தில் தாளம், இசை மற்றும் இரவுகள்."),
            ("Label", t.label, "27 · Kandy · Chef"),
            ("Footnote", t.footnote, "Sent you an interest · 2h"),
            ("Section header", t.sectionHeader, "Birth details"),
            ("Badge", t.badge, "Verified"),
            ("Big number", t.bigNumber, "3 4 5 7 9"),
            ("Fact", t.fact, "Life path 9"),
        ]
    }

    var body: some View {
        let c = theme.colors
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(styles, id: \.0) { name, style, sample in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).textStyle(theme.type.badge).foregroundStyle(c.mut)
                        Text(sample).textStyle(style).foregroundStyle(c.fg)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(c.bg.ignoresSafeArea())
    }
}
