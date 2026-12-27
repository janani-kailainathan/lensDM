import SwiftUI

/// What a ⋯ menu can do with a real person or their post.
struct SafetyActions: ViewModifier {
    let creator: Creator
    var post: Post?
    @Binding var action: Action?
    /// After the post is deleted or the person blocked.
    var done: () -> Void = {}

    enum Action { case report, block, delete }

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .confirmationDialog(post == nil ? "Report @\(creator.handle)" : "Report this post", isPresented: shows(.report), titleVisibility: .visible) {
                ForEach(ReportReason.allCases) { reason in
                    Button(reason.label) { Task { await app.report(creator, post: post, reason: reason) } }
                }
            } message: {
                Text("They won't know it was you.")
            }
            .alert("Block @\(creator.handle)?", isPresented: shows(.block)) {
                Button("Cancel", role: .cancel) {}
                Button("Block", role: .destructive) { Task { if await app.block(creator) { done() } } }
            } message: {
                Text("You won't see each other any more. They are not told.")
            }
            .alert("Delete this post?", isPresented: shows(.delete)) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { Task { if let post, await app.delete(post) { done() } } }
            } message: {
                Text("This can't be undone.")
            }
    }

    private func shows(_ a: Action) -> Binding<Bool> {
        Binding(get: { action == a }, set: { if !$0, action == a { action = nil } })
    }
}

/// The items of that menu.
struct SafetyMenuItems: View {
    let isMine: Bool
    var link: SharedLink?
    var post: Post?
    /// With this, the menu can keep the person's posts out of the feed.
    var creator: Creator?
    @Binding var action: SafetyActions.Action?
    @Environment(AppModel.self) private var app

    var body: some View {
        if let link { ShareLink(item: link.url) { Label("Share", systemImage: "square.and.arrow.up") } }
        if let post, !isMine {
            let on = app.feed.savedPosts.contains(post.id)
            Button(on ? "Remove from saved" : "Save post", systemImage: on ? "bookmark.slash" : "bookmark") {
                Task { await app.setSaved(post, !on) }
            }
        }
        if let creator, !isMine {
            if app.muted.contains(creator.handle) {
                Button("Show their posts again", systemImage: "eye") { Task { await app.setMuted(creator, false) } }
            } else {
                Button("Not interested", systemImage: "eye.slash") { Task { await app.setMuted(creator, true) } }
            }
        }
        if isMine {
            Button("Delete post", systemImage: "trash", role: .destructive) { action = .delete }
        } else {
            Button("Report", systemImage: "flag") { action = .report }
            Button("Block", systemImage: "hand.raised", role: .destructive) { action = .block }
        }
    }
}
