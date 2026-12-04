import SwiftUI

/// One post in the feed: media, caption, match chip and the action rail.
struct FeedPostView: View {
    let post: Post
    let isCurrent: Bool
    let topInset: CGFloat
    /// Sideways drag applied to the photo carousel.
    let photoDrag: CGFloat
    let showsProgress: Bool
    @Binding var pickerOpen: Bool
    let onOpenProfile: (Creator) -> Void
    let onSheet: (FeedSheet) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private var feed: FeedModel { app.feed }

    var body: some View {
        let m = theme.media
        ZStack(alignment: .bottomLeading) {
            media

            LinearGradient(colors: [m.base.opacity(0), m.base.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)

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
                .padding(.bottom, post.media.isPhotos ? 34 : 24)

            rail
                .padding(.trailing, 8)
                .padding(.bottom, 118)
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
                .padding(.bottom, 430)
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
                        MediaView(source: photo, stripeWidth: 12)
                            .frame(width: w, height: w * 4 / 3)
                            .frame(width: w, height: geo.size.height)
                            .background(theme.media.base)
                    }
                }
                .offset(x: -CGFloat(i) * w + photoDrag)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 5) {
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
                .allowsHitTesting(false)
            }
        }
    }

    // MARK: Caption

    private var caption: some View {
        let m = theme.media
        let report = feed.report(for: post.creator)
        let facts = feed.facts(for: post.creator)
        return VStack(alignment: .leading, spacing: 8) {
            Button { onOpenProfile(post.creator) } label: {
                HStack(spacing: 5) {
                    Text("@\(post.creator.handle)")
                        .textStyle(theme.type.h3)
                        .lineLimit(1)
                    if post.creator.isVerified {
                        Image(.verified)
                            .font(.system(size: 15))
                            .foregroundStyle(m.verified)
                            .accessibilityLabel("Verified")
                    }
                }
                .foregroundStyle(m.fg)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("@\(post.creator.handle)")
            .accessibilityValue(post.creator.isVerified ? "Verified" : "")

            if report != nil || facts != nil {
                HStack(spacing: 8) {
                    if let report {
                        Button {
                            Haptics.tap()
                            onSheet(.match(post.creator))
                        } label: {
                            HStack(spacing: 5) {
                                Image(.favorite).font(.system(size: 13))
                                Text("\(report.percent)% match")
                                    .textStyle(theme.type.labelStrong)
                                    .monospacedDigit()
                            }
                            .foregroundStyle(m.onAccent)
                            .padding(.leading, 8).padding(.trailing, 10)
                            .frame(height: 28)
                            .background(Capsule().fill(m.accent))
                            .shadow(color: .black.opacity(0.25), radius: 5, y: 2)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Compatibility \(report.percent) percent. See details")
                    }
                    if let facts {
                        Text(facts.summary)
                            .textStyle(theme.type.label)
                            .foregroundStyle(m.fg)
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                            .allowsHitTesting(false)
                    }
                }
            }

            ExpandableCaption(caption: post.caption, tags: post.tags)

            HStack(spacing: 5) {
                Image(.musicNote).font(.system(size: 11))
                Text(post.sound).textStyle(theme.type.caption).lineLimit(1)
            }
            .foregroundStyle(m.fgMuted)
            .allowsHitTesting(false)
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
                    Avatar(initial: post.creator.initial, tint: Color(hex: post.creator.tint.a), size: 50,
                           ring: post.creator.isFeatured ? m.gold : m.fg)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(post.creator.name)'s profile")
                .frame(height: 62, alignment: .top)

                Button { app.toggleFollow(post.creator) } label: {
                    Image(following ? .check : .add)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(m.base)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(following ? m.fg : m.accent))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(following ? "Unfollow" : "Follow")
            }

            likeButton(reaction)

            railButton(icon: .chatBubble, text: Format.compact(feed.commentCount(post)), label: "Comments") {
                onSheet(.comments(post))
            }
            railButton(icon: .remix, text: "Remix", label: "Remix") { onSheet(.remix(post)) }
            railButton(icon: .share, text: Format.compact(post.shareCount), label: "Share") { onSheet(.share(post)) }

            Stripes(a: Color(hex: post.creator.tint.a), b: m.base, width: 4)
                .clipShape(Circle())
                .padding(8)
                .background(Circle().fill(m.panel))
                .frame(width: 44, height: 44)
                .rotationEffect(.degrees(isCurrent && !feed.paused ? (feed.progress[post.id] ?? 0) * 720 : 0))
                .accessibilityHidden(true)
        }
        .frame(width: 64)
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
                    Text(reaction.glyph).font(.custom(FontFace.name(.sans, .regular), size: 30))
                } else {
                    Image(.favorite).font(.system(size: 30))
                }
            }
            .foregroundStyle(color)
            .frame(width: 36, height: 36)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            Text(Format.compact(feed.likeCount(post)))
                .textStyle(theme.type.label)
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

    private func railButton(icon: Icon, text: String, label: String, action: @escaping () -> Void) -> some View {
        let m = theme.media
        return Button(action: action) {
            VStack(spacing: 4) {
                Image(icon)
                    .font(.system(size: 28))
                    .frame(width: 36, height: 34)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                Text(text)
                    .textStyle(theme.type.label)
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
        if post.media.isPhotos {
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
            .padding(.bottom, 6)
        } else {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(m.fg.opacity(0.18))
                    Rectangle().fill(m.fg).frame(width: g.size.width * (feed.progress[post.id] ?? 0))
                }
            }
            .frame(height: 3)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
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
                        Text(reaction.glyph).font(.custom(FontFace.name(.sans, .regular), size: 28)).foregroundStyle(color)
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

/// A caption cut to two lines, with "more" to read the rest.
private struct ExpandableCaption: View {
    let caption: String
    let tags: String
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shortHeight: CGFloat = 0

    private var text: Text {
        Text("\(caption) \(Text(tags).font(theme.type.bodyStrong.font(dynamicType)))")
    }

    var body: some View {
        let m = theme.media
        let truncated = fullHeight > shortHeight + 1
        VStack(alignment: .leading, spacing: 2) {
            text
                .textStyle(theme.type.body)
                .lineLimit(expanded ? nil : 2)
                .foregroundStyle(m.fg)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !expanded { shortHeight = $0 } }
                .background {
                    // Measures the caption at full length to know whether it was cut.
                    text.textStyle(theme.type.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
            if truncated || expanded {
                Button(expanded ? "less" : "more") {
                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                }
                .textStyle(theme.type.labelStrong)
                .foregroundStyle(m.fg)
                .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
