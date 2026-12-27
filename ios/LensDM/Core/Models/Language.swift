import Foundation
import Observation
import Synchronization

/// The language chosen in the app, which may differ from the phone's.
///
/// `Text("…")` and other SwiftUI texts follow the `locale` in the environment by
/// themselves. Everything that is a plain `String` goes through `tr`. Xcode
/// collects both kinds in `Localizable.xcstrings`.
nonisolated enum Language {
    /// Reading it in a view's body updates the view when the language changes.
    private(set) static var current: AppLanguage {
        get { store.value }
        set { store.value = newValue }
    }

    /// The app's language with the phone's region and 12 or 24 hour clock.
    static var locale: Locale { locale(of: current) }

    /// For the system's date pickers. In Sinhala iOS calls January දුරුතු and
    /// so on, the names of the lunar months, so these show English months.
    static var pickerLocale: Locale { locale(of: current == .sinhala ? .english : current) }

    private static func locale(of language: AppLanguage) -> Locale {
        var parts = Locale.Components(locale: .autoupdatingCurrent)
        parts.languageComponents = .init(languageCode: .init(language.rawValue), region: parts.region)
        return Locale(components: parts)
    }

    /// The months as people in Sri Lanka write them.
    fileprivate static let sinhalaMonths = ["ජනවාරි", "පෙබරවාරි", "මාර්තු", "අප්‍රේල්", "මැයි", "ජූනි", "ජූලි", "අගෝස්තු",
                                            "සැප්තැම්බර්", "ඔක්තෝබර්", "නොවැම්බර්", "දෙසැම්බර්"]

    /// Changes the language, also for the system's own pages (photo picker,
    /// permission questions) from the next start of the app. This is the same
    /// setting as Settings › Apps › LensDM › Language.
    static func choose(_ language: AppLanguage) {
        guard language != current else { return }
        current = language
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
    }

    /// The phone's own language, if the app has it.
    static var ofPhone: AppLanguage {
        Bundle.main.preferredLocalizations.first.flatMap { AppLanguage(rawValue: String($0.prefix(2))) } ?? .english
    }

    fileprivate static var bundle: Bundle { bundles[current] ?? .main }

    private static let bundles: [AppLanguage: Bundle] = AppLanguage.allCases.reduce(into: [:]) { all, language in
        all[language] = Bundle.main.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    private static let store = Store()

    private final class Store: Observable, Sendable {
        private let registrar = ObservationRegistrar()
        private let language = Mutex(Language.ofPhone)

        var value: AppLanguage {
            get {
                registrar.access(self, keyPath: \.value)
                return language.withLock { $0 }
            }
            set {
                guard newValue != language.withLock({ $0 }) else { return }
                registrar.withMutation(of: self, keyPath: \.value) { language.withLock { $0 = newValue } }
            }
        }
    }
}

/// A text in the app's language: `tr("Interest sent to \(name)")`.
nonisolated func tr(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: Language.bundle, locale: Language.locale)
}

/// The same for fixed words that are stored or sent in English, such as a
/// community. Words that are not in the catalog stay as they are.
nonisolated func tr(word: String) -> String {
    Language.bundle.localizedString(forKey: word, value: word, table: "Words")
}

nonisolated extension Date {
    /// `formatted(date:time:)` in the app's language.
    func text(date: FormatStyle.DateStyle = .omitted, time: FormatStyle.TimeStyle = .omitted) -> String {
        text(FormatStyle(date: date, time: time))
    }

    /// The parts asked for, in the app's language: `text(.dateTime.day().month())`.
    func text(_ style: FormatStyle) -> String {
        let text = formatted(style.locale(Language.locale))
        guard Language.current == .sinhala else { return text }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Language.locale
        let month = calendar.component(.month, from: self) - 1
        return text.replacingOccurrences(of: calendar.monthSymbols[month], with: Language.sinhalaMonths[month])
    }
}
