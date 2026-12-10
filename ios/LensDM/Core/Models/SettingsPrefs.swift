import Foundation

/// Account preferences from Me › Settings. Saved with the account once the
/// backend is connected.
struct SettingsPrefs: Hashable, Sendable {
    enum Contact: String, CaseIterable, Sendable { case everyone = "Everyone", verified = "Verified only", fits = "Good matches" }
    enum Visibility: String, CaseIterable, Sendable { case everyone = "Everyone", verified = "Verified only", matches = "Matches only" }

    var contact: Contact = .verified
    var showActivity = true
    var visibility: Visibility = .everyone
    var paused = false
    var notifyInterests = true
    var notifyMessages = true
    var notifyHoroscope = false
    var quietHours = false
    var blindDateAvailable = true
    var blindDateMinutes = 3
    var dataSaver = false
    var blocked = ["spam.account"]
    var hiddenWords: [String] = []
    var dataRequested = false
}
