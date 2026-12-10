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
    /// Closes a panel that isn't a system sheet; sheets use `dismiss`.
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Text(title).textStyle(theme.type.h3).monospacedDigit().foregroundStyle(theme.colors.fg)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            HStack {
                Spacer()
                IconButton(icon: .close, label: "Close", size: 32, iconSize: 14,
                           foreground: theme.colors.mut, background: theme.colors.fill) {
                    if let onClose { onClose() } else { dismiss() }
                }
            }
            .padding(.trailing, 14)
        }
        .frame(height: 56)
    }
}

// MARK: - Comments

/// The comments panel: full width, 580pt tall, attached to the bottom edge
/// with 28pt top corners, as in the design. Shown by `CommentsPanel`.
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
        VStack(spacing: 0) {
            Capsule().fill(c.mut.opacity(0.5)).frame(width: 36, height: 5).padding(.top, 6)
                .accessibilityHidden(true)
            SheetHeader(title: "\(feed.commentCount(post).formatted()) comments", onClose: onClose)
                .padding(.top, -5)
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
            .padding(.horizontal, 12).padding(.top, 10)
            // Clear of the home indicator; closer to the keyboard when typing.
            .padding(.bottom, focused ? 10 : 30)
        }
        .task { await feed.loadComments(for: post) }
    }

    private func send() {
        app.feed.addComment(draft, to: post)
        draft = ""
    }
}

/// Slides the comments up over the feed, dimming it; tap the dimmed area or
/// drag the panel down to close.
struct CommentsPanel: View {
    let post: Post
    let onClose: () -> Void
    @State private var drag: CGFloat = 0
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
                .accessibilityLabel("Close comments")
                .accessibilityAddTraits(.isButton)
            CommentsSheet(post: post, onClose: onClose)
                .frame(maxHeight: 580)
                .background(
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                        .fill(theme.colors.card)
                        .ignoresSafeArea(.container, edges: .bottom)
                )
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
                .offset(y: drag)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { v in if v.startLocation.y < 70 { drag = max(0, v.translation.height) } }
                        .onEnded { v in
                            if drag > 120 || v.predictedEndTranslation.height > 260 && v.startLocation.y < 70 {
                                onClose()
                            } else {
                                withAnimation(.snappy) { drag = 0 }
                            }
                        }
                )
                .transition(.move(edge: .bottom))
                .accessibilityAddTraits(.isModal)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .themed(theme)
        .toastHost()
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

/// The design's share sheet, laid out like the iOS share sheet: the post
/// and its link, people, apps, then a list of actions.
struct ShareSheet: View {
    let post: Post
    /// Opens Remix (duet, stitch, green screen). Nil where remixing isn't offered.
    var onRemix: (() -> Void)? = nil
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    private struct Person { let name, initial: String; let tint: UInt32; let app: String; let appIcon: String; let appTint: UInt32 }
    private struct ShareApp { let name, icon: String; let colors: [UInt32] }

    private static let people: [Person] = [
        Person(name: "Amma", initial: "A", tint: 0xFF9500, app: "Messages", appIcon: "message.fill", appTint: 0x34C759),
        Person(name: "Nadia Rahman", initial: "N", tint: 0xAF52DE, app: "WhatsApp", appIcon: "phone.bubble.fill", appTint: 0x25D366),
        Person(name: "Dilan", initial: "D", tint: 0x5AC8FA, app: "AirDrop", appIcon: "dot.radiowaves.left.and.right", appTint: 0x007AFF),
        Person(name: "Nethmi Silva", initial: "N", tint: 0xFF2D55, app: "Messages", appIcon: "message.fill", appTint: 0x34C759),
    ]

    private static let apps: [ShareApp] = [
        ShareApp(name: "AirDrop", icon: "dot.radiowaves.left.and.right", colors: [0x6FD3FF, 0x0A84FF]),
        ShareApp(name: "Messages", icon: "message.fill", colors: [0x6BF38A, 0x28C840]),
        ShareApp(name: "Mail", icon: "envelope.fill", colors: [0x5BC0FF, 0x1A6FF2]),
        ShareApp(name: "WhatsApp", icon: "phone.bubble.fill", colors: [0x25D366, 0x25D366]),
        ShareApp(name: "Notes", icon: "note.text", colors: [0xFFE680, 0xFFCC00]),
    ]

    private var link: String { "lensdm.com/@\(post.creator.handle)/\(post.id)" }

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 0) {
                    Rectangle().fill(c.bd).frame(height: 0.5).padding(.horizontal, 16)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(Self.people, id: \.name) { person in
                                Button { done("Sent to \(person.name.split(separator: " ")[0]) with \(person.app)") } label: {
                                    tile(name: person.name) {
                                        Text(person.initial).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                                            .frame(width: 60, height: 60)
                                            .background(Circle().fill(Color(hex: person.tint)))
                                            .overlay(alignment: .bottomTrailing) {
                                                Image(systemName: person.appIcon)
                                                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                                    .frame(width: 22, height: 22)
                                                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(hex: person.appTint)))
                                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(c.bg, lineWidth: 2))
                                                    .offset(x: 2, y: 2)
                                            }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Send to \(person.name) with \(person.app)")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 16)
                    }
                    .scrollIndicators(.hidden)
                    Rectangle().fill(c.bd).frame(height: 0.5).padding(.horizontal, 16)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(Self.apps, id: \.name) { shareApp in
                                Button { done("Shared with \(shareApp.name)") } label: {
                                    tile(name: shareApp.name) {
                                        Image(systemName: shareApp.icon)
                                            .font(.system(size: 27))
                                            .foregroundStyle(.white)
                                            .frame(width: 60, height: 60)
                                            .background(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(LinearGradient(colors: shareApp.colors.map { Color(hex: $0) },
                                                                         startPoint: .top, endPoint: .bottom))
                                            )
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            Button { app.showToast("More apps are not built yet") } label: {
                                tile(name: "More") {
                                    Image(systemName: "ellipsis").font(.system(size: 24, weight: .semibold)).foregroundStyle(c.fg)
                                        .frame(width: 60, height: 60)
                                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.fill))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 16).padding(.bottom, 20)
                    }
                    .scrollIndicators(.hidden)
                    actions
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .ldSheet(height: onRemix == nil ? 600 : 644, background: c.bg)
    }

    private var header: some View {
        let c = theme.colors
        return HStack(alignment: .top, spacing: 12) {
            Stripes(a: Color(hex: post.creator.tint.a), b: Color(hex: post.creator.tint.b), width: 8)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(post.creator.name) on LensDM").font(.system(size: 15, weight: .semibold)).foregroundStyle(c.fg).lineLimit(1)
                Text(link).font(.system(size: 13)).foregroundStyle(c.mut).lineLimit(1)
                Button { app.showToast("Share options are not built yet") } label: {
                    HStack(spacing: 2) {
                        Text("Options").font(.system(size: 13, weight: .semibold))
                        Image(.chevronRight).font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(c.fg)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(c.fill))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            IconButton(icon: .close, label: "Close", size: 30, iconSize: 13,
                       foreground: c.mut, background: c.fill) { dismiss() }
                .fontWeight(.semibold)
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var actions: some View {
        let c = theme.colors
        let rows: [(String, String, Bool, String)] = [
            ("Copy", Icon.copy.rawValue, false, "Copied \(link)"),
            ("Save Video", "square.and.arrow.down", false, "Saved to Photos"),
            ("Add to Favourites", "star", false, "Added to Favourites"),
            ("Not Interested", Icon.incognito.rawValue, false, "You will see fewer posts like this"),
            ("Report", "flag", true, "Thanks. Our team will review this post"),
        ]
        return VStack(spacing: 0) {
            if let onRemix {
                Button(action: onRemix) { actionRow("Remix", Icon.remix.rawValue, color: c.fg, last: false) }
                    .buttonStyle(.plain)
            }
            ForEach(Array(rows.enumerated()), id: \.element.0) { i, row in
                Button {
                    if row.0 == "Copy" { UIPasteboard.general.string = "https://" + link }
                    done(row.3)
                } label: {
                    actionRow(row.0, row.1, color: row.2 ? c.err : c.fg, last: i == rows.count - 1)
                }
                .buttonStyle(.plain)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func actionRow(_ label: String, _ symbol: String, color: Color, last: Bool) -> some View {
        HStack(spacing: 12) {
            Text(label).textStyle(theme.type.body)
            Spacer()
            Image(systemName: symbol).font(.system(size: 19))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(theme.colors.bd).frame(height: 0.5) }
        }
    }

    private func tile<Icon: View>(name: String, @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 6) {
            icon()
            Text(name)
                .font(.system(size: 12))
                .foregroundStyle(theme.colors.fg)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(width: 76)
    }

    private func done(_ message: String) {
        dismiss()
        app.showToast(message)
    }
}
