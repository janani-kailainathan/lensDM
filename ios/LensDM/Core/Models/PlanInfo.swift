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
    private var day: String { (until ?? .now).formatted(date: .long, time: .omitted) }

    /// For the row in Settings.
    var short: String {
        if grace { return "Payment failed" }
        return switch kind {
        case .trial: "Free month"
        case .basic: "Monthly"
        case .plus: "Monthly with AI"
        case .none: "Ended"
        }
    }

    var detail: String {
        if grace { return "Your last payment didn't work. Fix it before \(day) to keep using LensDM." }
        return switch kind {
        case .trial: "LensDM is free for you until \(day). Nothing is charged when the free month ends."
        case .basic, .plus: renews ? "Renews on \(day)." : "Ends on \(day). It won't renew."
        case .none: "Your free month or plan has ended. Nothing is deleted: your matches, chats and photos are waiting for you."
        }
    }

    /// Worth telling the person about: the free month is nearly over, or a
    /// payment failed.
    var needsAttention: Bool {
        active && (grace || (kind == .trial && (until ?? .distantFuture) < .now + 3 * 24 * 3600))
    }
}
