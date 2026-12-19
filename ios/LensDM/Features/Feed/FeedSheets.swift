import SwiftUI

// Sheets opened from the feed: stock iOS sheets (system background,
// detents, inline title and close button), as in "Design rule" in the iOS
// README.

// MARK: - Comments

/// A post's comments: a sheet at half or full height, with the composer
/// pinned at the bottom.
struct CommentsSheet: View {
    let post: Post
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let c = theme.colors
        let feed = app.feed
        NavigationStack {
            ScrollView {
                if feed.comments[post.id] == nil {
                    SkeletonRows(count: 4, avatar: 38).padding(.vertical, 8)
                } else if feed.comments[post.id]?.isEmpty == true {
                    EmptyState(icon: .chatBubble, title: "No comments yet", message: "Start the conversation.")
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array((feed.comments[post.id] ?? []).enumerated()), id: \.element.id) { i, comment in
                        HStack(alignment: .top, spacing: 12) {
                            Avatar(initial: String(comment.author.prefix(1)),
                                   tint: comment.mine ? Color(hex: app.me.tint.a) : theme.avatarTint(i), size: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(comment.author).textStyle(theme.type.label).foregroundStyle(c.mut)
                                Text(comment.text).textStyle(theme.type.body).foregroundStyle(c.fg)
                                Text("\(comment.time) · Reply").textStyle(theme.type.label).foregroundStyle(c.mut)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button { feed.toggleLike(comment, on: post) } label: {
                                VStack(spacing: 2) {
                                    Image(comment.liked ? .favorite : .favoriteOutline)
                                        .font(.system(size: 17))
                                        .foregroundStyle(comment.liked ? c.pri : c.mut)
                                    Text(Format.compact(comment.likes + (comment.liked ? 1 : 0)))
                                        .textStyle(theme.type.caption).monospacedDigit().foregroundStyle(c.mut)
                                }
                                .frame(width: 44)
                                .padding(.top, 4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(comment.liked ? "Unlike comment" : "Like comment")
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
                .padding(.vertical, 8)
            }
            .safeAreaBar(edge: .bottom) {
                HStack(spacing: 10) {
                    Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 36)
                    TextField("Add a comment…", text: $draft)
                        .textStyle(theme.type.body)
                        .foregroundStyle(c.fg)
                        .focused($focused)
                        .submitLabel(.send)
                        .onSubmit(send)
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .background(Capsule().fill(c.pop))
                        .overlay(Capsule().strokeBorder(c.bd, lineWidth: 1))
                    let ready = !draft.trimmingCharacters(in: .whitespaces).isEmpty
                    Button(action: send) {
                        Image(.arrowUpward)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(ready ? c.pfg : c.mut)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(ready ? c.pri : c.pop))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Post comment")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .navigationTitle("\(feed.commentCount(post).formatted()) comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close, action: onClose)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { await feed.loadComments(for: post) }
    }

    private func send() {
        app.feed.addComment(draft, to: post)
        draft = ""
    }
}

// MARK: - Remix

/// Duet, stitch or green screen with a post.
struct RemixSheet: View {
    let post: Post
    let start: (CreateMode) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        let options: [(CreateMode, Icon, String, String)] = [
            (.duet, .remix, "Duet", "Record side by side with the original"),
            (.stitch, .stitch, "Stitch", "Use up to 5 seconds, then add your part"),
            (.green, .greenScreen, "Green screen", "Put this video behind you"),
        ]
        NavigationStack {
            List {
                Section {
                    ForEach(options, id: \.0) { mode, icon, title, desc in
                        Button { start(mode) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title).foregroundStyle(theme.colors.fg)
                                    Text(desc).font(.subheadline).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(icon)
                            }
                        }
                    }
                } footer: {
                    Text("Original by @\(post.creator.handle) · credited automatically")
                }
            }
            .navigationTitle("Remix this video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Share

/// The system share sheet for a post's link.
struct SystemShareSheet: UIViewControllerRepresentable {
    let post: Post

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let url = URL(string: "https://lensdm.com/@\(post.creator.handle)/\(post.id)")!
        return UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
