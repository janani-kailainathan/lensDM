import SwiftUI

/// Where things stand with a real person: send a request, take it back,
/// accept theirs, or write to them.
struct RequestButton: View {
    let creator: Creator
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
            .buttonStyle(.ld(prominent ? .primary : .tonal, size: .compact))
            .allowsHitTesting(!busy)
            .confirmationDialog("Take back your interest?", isPresented: $confirmsWithdraw, titleVisibility: .visible) {
                Button("Take back", role: .destructive) { run { await app.withdrawRequest(to: creator) } }
            } message: {
                Text("You can ask \(creator.firstName) again after 24 hours.")
            }
    }

    private func act() {
        switch app.interestState(with: creator) {
        case .none: run { await app.sendRequest(to: creator) }
        case .sent: confirmsWithdraw = true
        case .received: run { if let i = app.inbox.interest(with: creator) { await app.acceptRequest(i) } }
        case .accepted: app.openChat(with: creator)
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
