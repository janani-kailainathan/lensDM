import SwiftUI

/// One post in the feed: media, caption, match chip and the action rail.
struct FeedPostView: View {
    let post: Post
    let isCurrent: Bool
    let topInset: CGFloat
    /// Height of the tab bar and home indicator over the bottom of the media.
    let bottomInset: CGFloat
    /// Sideways drag applied to the photo carousel.
    let photoDrag: CGFloat
    let showsProgress: Bool
    @Binding var pickerOpen: Bool
    let onOpenProfile: (Creator) -> Void
    let onSheet: (FeedSheet) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private var feed: FeedModel { app.feed }
    /// A real post: only what the server can do is offered.
    private var isLive: Bool { post.creator.profileID != nil }
    @State private var action: SafetyActions.Action?

    var body: some View {
        let m = theme.media
        ZStack(alignment: .bottomLeading) {
            media

            LinearGradient(colors: [m.base.opacity(0), m.base.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .frame(height: 420)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)

            if captionOpen {
                LinearGradient(stops: [.init(color: m.base.opacity(0), location: 0),
                                       .init(color: m.base.opacity(0.55), location: 0.55),
                                       .init(color: m.base.opacity(0.82), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .containerRelativeFrame(.vertical) { h, _ in h * 0.62 }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            if isCurrent && feed.paused {
                Image(.play)
                    .font(.system(size: 40))
                    .foregroundStyle(m.fg)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(m.base.opacity(0.45)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Paused")
            }

            caption
                .padding(.leading, 14)
                .padding(.trailing, 84)
                .padding(.bottom, bottomInset + (post.media.isPhotos ? 44 : 22))

            rail
                .padding(.trailing, 8)
                .padding(.bottom, bottomInset + 14)
                .frame(maxWidth: .infinity, alignment: .trailing)

            if showsProgress { progressIndicator }

            if isCurrent && pickerOpen {
                m.base.opacity(0.35)
                    .contentShape(Rectangle())
                    .onTapGesture { pickerOpen = false }
                    .accessibilityHidden(true)
                ReactionPicker(selected: feed.reactions[post.id]) { reaction in
                    Haptics.tap()
                    feed.pick(reaction, for: post)
                    pickerOpen = false
                }
                .padding(.trailing, 74)
                .padding(.bottom, bottomInset + 330)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .clipped()
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // MARK: Media

    @ViewBuilder
    private var media: some View {
        switch post.media {
        case let .video(source, _):
            MediaView(source: source, stripeWidth: 16)
        case let .photos(photos):
            GeometryReader { geo in
                let w = geo.size.width
                let i = feed.photoIndex[post.id] ?? 0
                HStack(spacing: 0) {
                    ForEach(Array(photos.enumerated()), id: \.offset) { _, photo in
                        MediaView(source: photo, stripeWidth: 12, fits: isLive)
                            .frame(width: w, height: isLive ? geo.size.height : w * 4 / 3)
                            .frame(width: w, height: geo.size.height)
                            .background(theme.media.base)
                    }
                }
                .offset(x: -CGFloat(i) * w + photoDrag)
            }
            .overlay(alignment: .topTrailing) {
                if post.media.photoCount > 1 { HStack(spacing: 5) {
                    Image(.photoLibrary).font(.system(size: 13))
                    Text("\((feed.photoIndex[post.id] ?? 0) + 1)/\(post.media.photoCount)")
                        .textStyle(theme.type.label)
                        .monospacedDigit()
                }
                .foregroundStyle(theme.media.fg)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(theme.media.base.opacity(0.6)))
                .padding(.top, topInset + 52)
                .padding(.trailing, 14)
                .allowsHitTesting(false) }
            }
        }
    }

    // MARK: Caption

    private var captionOpen: Bool { feed.openCaptions.contains(post.id) }

    /// The handle; tap it to read the caption, tags and sound.
    private var caption: some View {
        let m = theme.media
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { feed.toggleCaption(post) }
            } label: {
                HStack(spacing: 5) {
                    Text("@\(post.creator.handle)")
                        .textStyle(theme.type.h3)
                        .lineLimit(1)
                    if post.creator.isVerified {
                        Image(.verified)
                            .font(.system(size: 16))
                            .foregroundStyle(m.verified)
                            .accessibilityLabel("Verified")
                    } else if isLive {
                        Text("Not verified").textStyle(theme.type.caption)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(m.base.opacity(0.6)))
                    }
                }
                .foregroundStyle(m.fg)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("@\(post.creator.handle)")
            .accessibilityValue(post.creator.isVerified ? "Verified" : isLive ? "Not verified" : "")
            .accessibilityHint(captionOpen ? "Hides the caption" : "Shows the caption")

            if post.creator.fits {
                Label("Fits your preferences", systemImage: "heart.fill")
                    .textStyle(theme.type.caption)
                    .foregroundStyle(m.fg)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(m.base.opacity(0.6)))
                    .allowsHitTesting(false)
            }

            if captionOpen {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(post.caption.isEmpty ? tr("No caption") : post.caption)
                            .textStyle(theme.type.label)
                            .foregroundStyle(m.fg)
                            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { feed.toggleCaption(post) } }
                        if !post.tagList.isEmpty {
                            FlowLayout(spacing: 6) {
                                ForEach(post.tagList, id: \.self) { tag in
                                    Text(tag)
                                        .textStyle(theme.type.footnote)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(m.fg)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .glassEffect(.regular, in: .capsule)
                                }
                            }
                            .environment(\.colorScheme, .dark)
                        }
                        if !post.sound.isEmpty { HStack(spacing: 5) {
                            Image(.musicNote).font(.system(size: 13))
                            Text(post.sound).textStyle(theme.type.footnote).lineLimit(1)
                        }
                        .foregroundStyle(m.fg.opacity(0.75)) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: true)
                .scrollBounceBehavior(.basedOnSize)
                .transition(.opacity)
            }
        }
    }

    // MARK: Action rail

    private var rail: some View {
        let m = theme.media
        let reaction = feed.reactions[post.id]
        let following = app.isFollowing(post.creator)
        return VStack(spacing: 16) {
            ZStack(alignment: .bottom) {
                Button { onOpenProfile(post.creator) } label: {
                    // White ring for everyone; the gold featured ring is on the profile.
                    Avatar(initial: post.creator.initial, tint: Color(hex: post.creator.tint.a), size: 50, ring: m.fg,
                           photo: post.creator.photo)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(post.creator.name)'s profile")
                .frame(height: 62, alignment: .top)

                if !(isLive && app.isMe(post.creator)) { Button { app.toggleFollow(post.creator) } label: {
                    Image(following ? .check : .add)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(m.base)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(following ? m.fg : m.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(following ? "Unfollow" : "Follow") }
            }

            likeButton(reaction)

            if !isLive {
            railButton(icon: .chatBubble, text: Format.compact(feed.commentCount(post)), label: "Comments") {
                onSheet(.comments(post))
            }
            }
            if isLive { fitButton } else { matchButton }
            if post.audio != nil {
                let muted = app.sound.isMuted
                railButton(glyph: AnyView(Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 24))),
                           text: tr("Sound"), label: muted ? tr("Turn sound on") : tr("Turn sound off")) {
                    Haptics.tap()
                    app.sound.isMuted.toggle()
                }
                .accessibilityIdentifier(isCurrent && app.sound.isPlaying ? "playing" : "silent")
            }
            if !isLive {
            railButton(icon: .share, text: Format.compact(post.shareCount), label: "Share") { onSheet(.share(post)) }
            }
            moreMenu

            if !isLive {
            Stripes(a: Color(hex: post.creator.tint.a), b: m.base, width: 4)
                .clipShape(Circle())
                .padding(8)
                .background(Circle().fill(m.panel))
                .frame(width: 44, height: 44)
                .rotationEffect(.degrees(isCurrent && !feed.paused ? (feed.progress[post.id] ?? 0) * 720 : 0))
                .accessibilityHidden(true)
            }
        }
        .frame(width: 64)
        .modifier(SafetyActions(creator: post.creator, post: post, action: $action))
    }

    /// Compatibility with this person, for people who fit the user's
    /// preference; others just say "Match".
    private var matchButton: some View {
        let m = theme.media
        let report = feed.report(for: post.creator)
        let fits = app.fitsPreference(post.creator)
        return Button {
            if fits, report != nil {
                Haptics.tap()
                onSheet(.match(post.creator))
            } else {
                app.showToast("\(post.creator.firstName) isn't a \(app.me.seeking.rawValue.lowercased()), so there is no match score")
            }
        } label: {
            VStack(spacing: 4) {
                VennGlyph(lineWidth: 2.4)
                    .frame(width: 34, height: 22)
                    .frame(width: 36, height: 34)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                Text(fits && report != nil ? "\(report!.percent)%" : "Match")
                    .textStyle(theme.type.railCount)
                    .monospacedDigit()
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            }
            .foregroundStyle(m.fg)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fits && report != nil ? "Match \(report!.percent) percent. See details" : "Match")
    }

    /// The score of a real person in the first system the user picked. There is
    /// no overall one, because the systems can't be compared.
    @ViewBuilder
    private var fitButton: some View {
        if let main = app.fit(with: post.creator)?.main {
            railButton(glyph: AnyView(VennGlyph(lineWidth: 2.4).frame(width: 34, height: 22)), text: main.scoreText,
                       label: tr("Match, \(main.system.name)")) { Haptics.tap(); onSheet(.fit(post.creator)) }
        } else if feed.needsBirthDetails, post.creator.fits, !app.isNonBeliever {
            railButton(glyph: AnyView(VennGlyph(lineWidth: 2.4).frame(width: 34, height: 22)), text: tr("Match"), label: tr("Match")) {
                app.openMyChart()
                app.showToast(tr("Add your birth details to see match scores."))
            }
        }
    }

    private func likeButton(_ reaction: Reaction?) -> some View {
        let m = theme.media
        let color: Color = switch reaction?.tone {
        case .accent: m.accent
        case .gold: m.gold
        case .plain, nil: m.fg
        }
        return VStack(spacing: 4) {
            Group {
                if let reaction, reaction != .love {
                    Text(reaction.glyph).font(.system(size: 30))
                } else {
                    Image(.favorite).font(.system(size: 30))
                }
            }
            .foregroundStyle(color)
            .frame(width: 36, height: 36)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            Text(Format.compact(feed.likeCount(post)))
                .textStyle(theme.type.railCount)
                .monospacedDigit()
                .foregroundStyle(m.fg)
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); feed.toggleLove(post) }
        .onLongPressGesture(minimumDuration: 0.42) { Haptics.pop(); pickerOpen = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reaction == nil ? "Like" : "Reacted \(reaction!.label)")
        .accessibilityValue(Format.compact(feed.likeCount(post)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { feed.toggleLove(post) }
        .accessibilityAction(named: "Pick a reaction") { pickerOpen = true }
    }

    /// ⋯: Remix and the post's other actions, as a system menu.
    private var moreMenu: some View {
        Menu {
            if isLive { SafetyMenuItems(isMine: app.isMe(post.creator), link: .post(post.id), post: post, creator: post.creator, action: $action) } else {
            Button("Remix", systemImage: Icon.remix.rawValue) { onSheet(.remix(post)) }
            Button("Save Video", systemImage: "square.and.arrow.down") { app.showToast("Saved to Photos") }
            Button("Add to Favourites", systemImage: "star") { app.showToast("Added to Favourites") }
            Button("Not Interested", systemImage: Icon.incognito.rawValue) {
                app.showToast("You will see fewer posts like this")
            }
            Divider()
            Button("Report", systemImage: "flag", role: .destructive) {
                app.showToast("Thanks. Our team will review this post")
            }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(theme.media.fg)
                .frame(width: 36, height: 34)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        }
        .accessibilityLabel("More")
        // A menu doesn't keep its taps to itself: the feed would pause the post.
        .simultaneousGesture(DragGesture(minimumDistance: 0))
    }

    private func railButton(icon: Icon, text: String, label: String, action: @escaping () -> Void) -> some View {
        railButton(glyph: AnyView(Image(icon).font(.system(size: 28))), text: text, label: label, action: action)
    }

    private func railButton(glyph: AnyView, text: String, label: String, action: @escaping () -> Void) -> some View {
        let m = theme.media
        return Button(action: action) {
            VStack(spacing: 4) {
                glyph
                    .frame(width: 36, height: 34)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                Text(text)
                    .textStyle(theme.type.railCount)
                    .monospacedDigit()
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            }
            .foregroundStyle(m.fg)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(text == label ? "" : text)
    }

    // MARK: Progress

    @ViewBuilder
    private var progressIndicator: some View {
        let m = theme.media
        if post.media.photoCount > 1 {
            let i = feed.photoIndex[post.id] ?? 0
            HStack(spacing: 0) {
                ForEach(0..<post.media.photoCount, id: \.self) { j in
                    Button { withAnimation(.smooth(duration: 0.3)) { feed.showPhoto(j, of: post) } } label: {
                        Capsule()
                            .fill(j == i ? m.fg : m.fg.opacity(0.45))
                            .frame(width: j == i ? 18 : 6, height: 6)
                            .padding(.horizontal, 3).padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo \(j + 1) of \(post.media.photoCount)")
                }
            }
            .animation(.easeOut(duration: 0.25), value: i)
            .frame(maxWidth: .infinity)
            .padding(.bottom, bottomInset + 4)
        }
    }
}

/// Reactions offered by holding the heart.
struct ReactionPicker: View {
    let selected: Reaction?
    let pick: (Reaction) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let m = theme.media
        HStack(spacing: 2) {
            ForEach(Reaction.allCases) { reaction in
                let color: Color = switch reaction.tone {
                case .accent: m.accent
                case .gold: m.gold
                case .plain: m.fg
                }
                Button { pick(reaction) } label: {
                    VStack(spacing: 4) {
                        Text(reaction.glyph).font(.system(size: 28)).foregroundStyle(color)
                        Text(reaction.label).textStyle(theme.type.caption).foregroundStyle(m.fg)
                    }
                    .frame(width: 52)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(selected == reaction ? m.panelSelected : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(reaction.label)
                .accessibilityAddTraits(selected == reaction ? [.isSelected] : [])
            }
        }
        .padding(8)
        .background(Capsule().fill(m.panel))
        .overlay(Capsule().strokeBorder(m.panelBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 15, y: 12)
        .transition(.scale(scale: 0.8, anchor: .trailing).combined(with: .opacity))
    }
}
