import SwiftUI

extension View {
    /// Presents sheet content in the app's style at a fixed height.
    func ldSheet(height: CGFloat? = nil, detents: Set<PresentationDetent>? = nil, background: Color? = nil) -> some View {
        modifier(LDSheetStyle(detents: detents ?? height.map { [.height($0)] } ?? [.large], background: background))
    }
}

private struct LDSheetStyle: ViewModifier {
    let detents: Set<PresentationDetent>
    let background: Color?
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .presentationDetents(detents)
            .presentationBackground(background ?? theme.colors.card)
            .presentationDragIndicator(.visible)
    }
}

/// Centered sheet title with a close button.
struct SheetHeader: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Text(title).textStyle(theme.type.h3).monospacedDigit().foregroundStyle(theme.colors.fg)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            HStack {
                Spacer()
                IconButton(icon: .close, label: "Close", size: 32, iconSize: 14,
                           foreground: theme.colors.mut, background: theme.colors.fill) { dismiss() }
            }
            .padding(.trailing, 14)
        }
        .frame(height: 56)
    }
}

// MARK: - Comments

struct CommentsSheet: View {
    let post: Post
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let c = theme.colors
        let feed = app.feed
        VStack(spacing: 0) {
            SheetHeader(title: "\(feed.commentCount(post).formatted()) comments")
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
                                        .foregroundStyle(comment.liked ? Color(hex: 0xFF375F) : c.mut)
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
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 12)
        }
        .ldSheet(detents: [.fraction(0.68), .large])
        .task { await feed.loadComments(for: post) }
    }

    private func send() {
        app.feed.addComment(draft, to: post)
        draft = ""
    }
}

// MARK: - Remix

struct RemixSheet: View {
    let post: Post
    let start: (CreateMode) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let options: [(CreateMode, Icon, String, String)] = [
            (.duet, .remix, "Duet", "Record side by side with the original"),
            (.stitch, .stitch, "Stitch", "Use up to 5 seconds, then add your part"),
            (.green, .greenScreen, "Green screen", "Put this video behind you"),
        ]
        VStack(alignment: .leading, spacing: 6) {
            Text("Remix this video").textStyle(theme.type.h2).foregroundStyle(c.fg).padding(.horizontal, 4)
            Text("Original by @\(post.creator.handle) · credited automatically")
                .textStyle(theme.type.label).foregroundStyle(c.mut)
                .padding(.horizontal, 4).padding(.bottom, 8)
            ForEach(options, id: \.0) { mode, icon, title, desc in
                Button { start(mode) } label: {
                    HStack(spacing: 14) {
                        Image(icon)
                            .font(.system(size: 22))
                            .foregroundStyle(c.pri)
                            .frame(width: 48, height: 48)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.pop))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).textStyle(theme.type.bodyMedium).foregroundStyle(c.fg)
                            Text(desc).textStyle(theme.type.body).foregroundStyle(c.mut)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12).padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.top, 22)
        .frame(maxHeight: .infinity, alignment: .top)
        .ldSheet(height: 390)
    }
}

// MARK: - Share

struct ShareSheet: View {
    let post: Post
    /// Opens Remix (duet, stitch, green screen). Nil where remixing isn't offered.
    var onRemix: (() -> Void)? = nil
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let options: [(Icon, String, Bool, String)] = [
            (.link, "Copy link", false, "Copied lensdm.com/@\(post.creator.handle)/\(post.id)"),
            (.send, "Send", false, "Pick a friend to send to"),
            (.download, "Save", false, "Saved to your camera roll"),
            (.notForMe, "Not for me", false, "You will see fewer videos like this"),
            (.flag, "Report", true, "Thanks. We will review this video"),
        ]
        VStack(alignment: .leading, spacing: 18) {
            Text("Share").textStyle(theme.type.h2).foregroundStyle(c.fg).padding(.horizontal, 4)
            if let onRemix {
                Button(action: onRemix) {
                    HStack(spacing: 12) {
                        Image(.remix)
                            .font(.system(size: 17))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(c.pri))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Remix").textStyle(theme.type.body).foregroundStyle(c.fg)
                            Text("Duet, stitch or green screen").textStyle(theme.type.footnote).foregroundStyle(c.mut)
                        }
                        Spacer()
                        Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(c.mut)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 4) {
                ForEach(options, id: \.1) { icon, label, danger, message in
                    Button {
                        if icon == .link { UIPasteboard.general.string = "https://lensdm.com/@\(post.creator.handle)/\(post.id)" }
                        dismiss()
                        app.showToast(message)
                    } label: {
                        VStack(spacing: 8) {
                            Image(icon)
                                .font(.system(size: 22))
                                .foregroundStyle(danger ? c.err : c.fg)
                                .frame(width: 54, height: 54)
                                .background(Circle().fill(c.pop))
                            Text(label)
                                .textStyle(theme.type.caption)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(c.fg)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
            Button("Cancel") { dismiss() }
                .buttonStyle(.ld(.tonal, size: .regular))
        }
        .padding(.horizontal, 16).padding(.top, 22)
        .frame(maxHeight: .infinity, alignment: .top)
        .ldSheet(height: onRemix == nil ? 260 : 330)
    }
}
