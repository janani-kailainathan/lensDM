import SwiftUI

/// Where things stand with a real person: send a request, take it back,
/// accept theirs, or write to them.
struct RequestButton: View {
    let creator: Creator
    var size: LDButtonStyle.Size = .compact
    /// Set inside a sheet. What comes next is on the page behind it, so the
    /// sheet has to close first.
    var closeSheet: (() -> Void)? = nil
    @Environment(AppModel.self) private var app
    @State private var busy = false
    @State private var confirmsWithdraw = false

    var body: some View {
        let (label, icon, prominent): (String, Icon, Bool) = switch app.interestState(with: creator) {
        case .none: (tr("Send interest"), .favorite, true)
        case .sent: (tr("Interest sent"), .check, false)
        case .received: (tr("Accept interest"), .favorite, true)
        case .accepted: (tr("Message"), .chatBubble, true)
        }
        Button { act() } label: { Label(label, systemImage: icon.rawValue) }
            .buttonStyle(.ld(prominent ? .primary : .tonal, size: size))
            .allowsHitTesting(!busy)
            .confirmationDialog("Take back your interest?", isPresented: $confirmsWithdraw, titleVisibility: .visible) {
                Button("Take back", role: .destructive) { run { await app.withdrawRequest(to: creator) } }
            } message: {
                Text("You can ask \(creator.firstName) again after 24 hours.")
            }
    }

    private func act() {
        switch app.interestState(with: creator) {
        case .none: run {
            if app.verification.status != .verified { await close() } // asks to get verified
            await app.sendRequest(to: creator)
        }
        case .sent: confirmsWithdraw = true
        case .received: run {
            guard let i = app.inbox.interest(with: creator) else { return }
            await close()
            await app.acceptRequest(i)
        }
        case .accepted: run { await close(); app.openChat(with: creator) }
        }
    }

    private func close() async {
        guard let closeSheet else { return }
        closeSheet()
        try? await Task.sleep(for: .milliseconds(600)) // until it is gone
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
