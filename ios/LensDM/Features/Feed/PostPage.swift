import SwiftUI

/// One real post on a page of its own.
struct PostPage: View {
    let post: Post
    /// Opens the author. Nil on the way from their profile.
    var openPerson: ((Creator) -> Void)?
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var action: SafetyActions.Action?

    var body: some View {
        let c = theme.colors, reaction = app.feed.reactions[post.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TabView {
                    ForEach(Array(photos.enumerated()), id: \.offset) { _, photo in
                        MediaView(source: photo, fits: true)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
                .containerRelativeFrame(.horizontal)
                .aspectRatio(3 / 4, contentMode: .fit)
                .background(theme.media.base)
                .accessibilityLabel(photos.count == 1 ? "Photo" : "\(photos.count) photos")

                VStack(alignment: .leading, spacing: 10) {
                    if let openPerson, !app.isMe(post.creator) {
                        Button { openPerson(post.creator) } label: { author }.buttonStyle(.plain)
                    }
                    HStack(spacing: 24) {
                    Button { Haptics.tap(); app.feed.toggleLove(post) } label: {
                        Label("\(app.feed.likeCount(post))", systemImage: reaction == nil ? "heart" : "heart.fill")
                            .textStyle(theme.type.bodyStrong).monospacedDigit()
                            .foregroundStyle(reaction == nil ? c.fg : c.pri)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reaction == nil ? "Like" : "Unlike")
                    .accessibilityValue("\(app.feed.likeCount(post))")
                    if !app.isMe(post.creator), post.creator.fits || app.interestState(with: post.creator) != .none {
                        RequestButton(creator: post.creator, style: .inline)
                    }
                    Spacer()
                    if post.audio != nil { soundButton }
                    }
                    if post.isHidden {
                        Label("We hid this post from others because it broke our rules.", systemImage: "eye.slash")
                            .textStyle(theme.type.label).foregroundStyle(c.mut)
                    }
                    if !post.caption.isEmpty {
                        Text(post.caption).textStyle(theme.type.body).foregroundStyle(c.fg).textSelection(.enabled)
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
        .background(c.bg.ignoresSafeArea())
        .playsSound(post.audio)
        .navigationTitle("@\(post.creator.handle)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: Icon.moreHoriz.rawValue) { SafetyMenuItems(isMine: app.isMe(post.creator), link: post.isHidden ? nil : .post(post.id), post: post, creator: post.creator, action: $action) }
            }
        }
        .modifier(SafetyActions(creator: post.creator, post: post, action: $action) { dismiss() })
    }

    private var author: some View {
        HStack(spacing: 10) {
            Avatar(initial: post.creator.initial, tint: Color(hex: post.creator.tint.a), size: 40, photo: post.creator.photo)
            Text(post.creator.name).textStyle(theme.type.h3).foregroundStyle(theme.colors.fg)
            if post.creator.isVerified {
                Image(.verified).font(.system(size: 14)).foregroundStyle(theme.colors.pri).accessibilityLabel("Verified")
            }
            Spacer()
            Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.colors.mut.opacity(0.6))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var soundButton: some View {
        let muted = app.sound.isMuted
        return Button { Haptics.tap(); app.sound.isMuted.toggle() } label: {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 18)).foregroundStyle(theme.colors.fg)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(muted ? "Turn sound on" : "Turn sound off")
        .accessibilityIdentifier(app.sound.isPlaying ? "playing" : "silent")
    }

    private var photos: [MediaSource] { if case let .photos(p) = post.media { p } else { [] } }
}
