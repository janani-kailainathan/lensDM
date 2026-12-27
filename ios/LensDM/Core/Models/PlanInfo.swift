import Foundation

/// What the signed-in person may use now, as the server has it.
struct PlanInfo: Equatable {
    enum Kind: String { case trial, basic, plus, none }

    let active: Bool
    let kind: Kind
    /// The end of the free month or of the paid month.
    let until: Date?
    let renews: Bool
    /// The last payment failed; `until` is the last chance.
    let grace: Bool
    /// Who is paid: "apple" or "website".
    let source: String?

    var isPaid: Bool { kind == .basic || kind == .plus }
    private var day: String { (until ?? .now).text(date: .long) }

    /// For the row in Settings.
    var short: String {
        if grace { return tr("Payment failed") }
        return switch kind {
        case .trial: tr("Free month")
        case .basic: tr("Monthly")
        case .plus: tr("Monthly with AI")
        case .none: tr("Ended")
        }
    }

    var detail: String {
        if grace { return tr("Your last payment didn't work. Fix it before \(day) to keep using LensDM.") }
        return switch kind {
        case .trial: tr("LensDM is free for you until \(day). Nothing is charged when the free month ends.")
        case .basic, .plus: renews ? tr("Renews on \(day).") : tr("Ends on \(day). It won't renew.")
        case .none: tr("Your free month or plan has ended. Nothing is deleted: your matches, chats and photos are waiting for you.")
        }
    }

    /// Worth telling the person about: the free month is nearly over, or a
    /// payment failed.
    var needsAttention: Bool {
        active && (grace || (kind == .trial && (until ?? .distantFuture) < .now + 3 * 24 * 3600))
    }
}
