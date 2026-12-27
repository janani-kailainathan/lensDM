import Foundation

/// 3 to 25 small letters, digits, dots or underscores, and the ending. People only
/// see and type what comes before it, like in an email address.
enum Username {
    static let ending = ".lens"

    /// What a suggestion starts with: Amaya and அமலா become amaya and amala.
    static func start(from firstName: String) -> String? {
        let latin = sinhalaInLatin(firstName).applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? firstName
        let letters = latin.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return letters.isEmpty ? nil : String(letters.prefix(20))
    }

    /// iOS doesn't know how to write Sinhala in English letters.
    private static func sinhalaInLatin(_ text: String) -> String {
        var latin = "", endsInA = false // a consonant is followed by a, unless a sign says otherwise
        for scalar in text.unicodeScalars {
            if let consonant = sinhalaConsonants[scalar] {
                latin += consonant + "a"
                endsInA = true
            } else if let sign = sinhalaSigns[scalar] {
                if endsInA { latin.removeLast() }
                latin += sign
                endsInA = false
            } else if scalar != "\u{200D}" { // joins letters
                latin += sinhalaVowels[scalar] ?? String(scalar)
                endsInA = false
            }
        }
        return latin
    }

    private static let sinhalaConsonants: [Unicode.Scalar: String] = [
        "ක": "k", "ඛ": "kh", "ග": "g", "ඝ": "gh", "ඞ": "n", "ඟ": "ng", "ච": "ch", "ඡ": "ch", "ජ": "j", "ඣ": "jh",
        "ඤ": "n", "ඥ": "gn", "ඦ": "nj", "ට": "t", "ඨ": "th", "ඩ": "d", "ඪ": "dh", "ණ": "n", "ඬ": "nd", "ත": "th",
        "ථ": "th", "ද": "d", "ධ": "dh", "න": "n", "ඳ": "nd", "ප": "p", "ඵ": "ph", "බ": "b", "භ": "bh", "ම": "m",
        "ඹ": "mb", "ය": "y", "ර": "r", "ල": "l", "ව": "w", "ශ": "sh", "ෂ": "sh", "ස": "s", "හ": "h", "ළ": "l", "ෆ": "f",
    ]
    /// After a consonant. The first one takes its a away.
    private static let sinhalaSigns: [Unicode.Scalar: String] = [
        "\u{0DCA}": "", "\u{0DCF}": "a", "\u{0DD0}": "a", "\u{0DD1}": "a", "\u{0DD2}": "i", "\u{0DD3}": "i", "\u{0DD4}": "u",
        "\u{0DD6}": "u", "\u{0DD8}": "ru", "\u{0DD9}": "e", "\u{0DDA}": "e", "\u{0DDB}": "ai", "\u{0DDC}": "o", "\u{0DDD}": "o",
        "\u{0DDE}": "au", "\u{0DF2}": "ru",
    ]
    private static let sinhalaVowels: [Unicode.Scalar: String] = [
        "අ": "a", "ආ": "a", "ඇ": "a", "ඈ": "a", "ඉ": "i", "ඊ": "i", "උ": "u", "ඌ": "u", "ඍ": "ru", "එ": "e", "ඒ": "e",
        "ඓ": "ai", "ඔ": "o", "ඕ": "o", "ඖ": "au", "\u{0D82}": "n",
    ]

    /// What the person types: amaya of amaya.lens.
    static func typed(_ username: String) -> String {
        username.hasSuffix(ending) ? String(username.dropLast(ending.count)) : username
    }

    /// The whole username, without dots at the ends of what was typed.
    static func full(_ typed: String) -> String {
        let name = typed.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return name.isEmpty ? "" : name + ending
    }

    /// Small letters, dots for spaces, and nothing that isn't allowed.
    static func cleaned(_ text: String) -> String {
        let allowed = text.lowercased().map { $0 == " " || $0 == "-" ? "." : $0 }
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_") }
        return String(Username.typed(String(allowed)).prefix(25))
    }
}
