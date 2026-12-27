import SwiftUI

/// Full-screen vertical feed with the prototype's gestures:
/// - swipe up / down: next or previous post
/// - tap: pause; double-tap: like with a burst
/// - press and hold (videos): 2× speed, slide sideways to scrub
/// - swipe left: open the creator's profile
/// - swipe sideways on a photo post: next or previous photo; past the last
///   photo opens the profile
struct FeedPager: View {
    let posts: [Post]
    let topInset: CGFloat
    /// Height of the tab bar and home indicator over the bottom of the media.
    let bottomInset: CGFloat
    @Binding var reveal: CGFloat
    @Binding var revealCreator: Creator?
    @Binding var pickerOpen: Bool
    let onOpenProfile: (Creator) -> Void
    let onSheet: (FeedSheet) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private enum DragAxis { case vertical, horizontal }

    @State private var dragY: CGFloat = 0
    @State private var dragX: CGFloat = 0
    @State private var axis: DragAxis?
    @State private var touching = false
    @State private var moved = false
    @State private var holdStarted = false
    @State private var scrubStart: Double = 0
    @State private var holdTask: Task<Void, Never>?
    @State private var tapTask: Task<Void, Never>?
    @State private var lastTap: Date?
    @State private var bursts: [Burst] = []

    private var feed: FeedModel { app.feed }
    private var current: Post? { posts.indices.contains(feed.index) ? posts[feed.index] : nil }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                theme.media.base

                if posts.isEmpty && feed.isLoading {
                    FeedSkeleton()
                        .frame(width: size.width, height: size.height)
                } else if posts.isEmpty {
                    Group {
                        if let problem = feed.problem {
                            FeedMessage(title: tr("Can't load posts"), text: problem, button: tr("Try again")) {
                                Task { await feed.refresh() }
                                Task { await app.catchUp() }
                            }
                        } else if app.isLive {
                            FeedMessage(title: tr("No posts yet"), text: tr("Be the first to share a photo."), button: tr("Create a post")) {
                                app.startCreate(.normal, source: nil)
                            }
                        } else {
                            EmptyFollowing { feed.select(.forYou) }
                        }
                    }
                        .frame(width: size.width, height: size.height)
                } else {
                    ForEach(visibleIndices, id: \.self) { i in
                        let post = posts[i]
                        let isCurrent = i == feed.index
                        FeedPostView(
                            post: post,
                            isCurrent: isCurrent,
                            topInset: topInset,
                            bottomInset: bottomInset,
                            photoDrag: isCurrent && isPhotoPaging(post) ? dragX : 0,
                            showsProgress: !(isCurrent && feed.holding),
                            pickerOpen: $pickerOpen,
                            onOpenProfile: onOpenProfile,
                            onSheet: onSheet
                        )
                        .frame(width: size.width, height: size.height)
                        .offset(
                            x: isCurrent && axis == .horizontal && !isPhotoPaging(post) ? dragX * 0.25 : 0,
                            y: CGFloat(i - feed.index) * size.height + (axis == .vertical ? dragY : 0)
                        )
                    }
                }

                if feed.refreshing && !posts.isEmpty {
                    ProgressView().tint(theme.media.fg)
                        .frame(width: size.width)
                        .padding(.top, topInset + 60)
                        .accessibilityLabel("Loading new posts")
                }

                if feed.holding, let post = current {
                    ScrubOverlay(post: post, progress: feed.progress[post.id] ?? 0, topInset: topInset, bottomInset: bottomInset)
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                }

                ForEach(bursts) { burst in
                    BurstView(burst: burst)
                }
                .allowsHitTesting(false)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .gesture(surfaceGesture(size: size))
        }
    }

    private var visibleIndices: [Int] {
        guard !posts.isEmpty else { return [] }
        return Array(max(0, feed.index - 1)...min(posts.count - 1, feed.index + 1))
    }

    /// Whether a sideways drag moves the photos (rather than revealing the
    /// profile, which happens past the last photo).
    private func isPhotoPaging(_ post: Post) -> Bool {
        guard post.media.isPhotos, axis == .horizontal else { return false }
        let last = (feed.photoIndex[post.id] ?? 0) == post.media.photoCount - 1
        return !(last && dragX < 0)
    }

    // MARK: Gesture

    private func surfaceGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { changed($0, size: size) }
            .onEnded { ended($0, size: size) }
    }

    private func changed(_ value: DragGesture.Value, size: CGSize) {
        guard let post = current, !pickerOpen else { return }
        if !touching {
            touching = true
            moved = false
            holdStarted = false
            scrubStart = feed.progress[post.id] ?? 0
            holdTask?.cancel()
            if !post.media.isPhotos {
                holdTask = Task {
                    try? await Task.sleep(for: .milliseconds(320))
                    guard !Task.isCancelled, touching, !moved else { return }
                    holdStarted = true
                    feed.holding = true
                    feed.paused = false
                }
            }
        }

        let dx = value.translation.width, dy = value.translation.height

        if holdStarted {
            if abs(dx) > 4 { feed.scrubbing = true }
            if feed.scrubbing {
                feed.progress[post.id] = min(0.999, max(0, scrubStart + Double(dx / size.width) * 1.3))
            }
            return
        }

        if !moved, hypot(dx, dy) > 8 {
            moved = true
            axis = abs(dy) > abs(dx) ? .vertical : .horizontal
            holdTask?.cancel()
        }
        guard moved else { return }

        if axis == .vertical {
            let atStart = feed.index == 0 && dy > 0
            let atEnd = feed.index == posts.count - 1 && dy < 0
            dragY = atStart || atEnd ? dy * 0.3 : dy
        } else if post.media.isPhotos {
            let i = feed.photoIndex[post.id] ?? 0
            let last = i == post.media.photoCount - 1
            dragX = i == 0 && dx > 0 ? dx * 0.3 : dx
            setReveal(last && dx < 0 ? dx : 0, for: post)
        } else {
            dragX = min(0, dx)
            setReveal(dragX, for: post)
        }
    }

    private func ended(_ value: DragGesture.Value, size: CGSize) {
        touching = false
        holdTask?.cancel()
        guard let post = current else { return }

        if holdStarted {
            holdStarted = false
            feed.holding = false
            feed.scrubbing = false
            return
        }

        if pickerOpen { return }

        if moved {
            let snap = Animation.smooth(duration: 0.38)
            if axis == .vertical {
                let flick = value.predictedEndTranslation.height
                var next = feed.index
                // Pulling the first post down looks for new ones.
                if next == 0, dragY > 40 { Task { await feed.refresh() } }
                if dragY < -90 || flick < -size.height * 0.4 { next += 1 }
                else if dragY > 90 || flick > size.height * 0.4 { next -= 1 }
                withAnimation(snap) {
                    feed.go(to: next, in: posts)
                    dragY = 0
                    axis = nil
                }
            } else if post.media.isPhotos {
                let n = post.media.photoCount, i = feed.photoIndex[post.id] ?? 0
                if dragX < -60, i < n - 1 {
                    withAnimation(snap) { feed.showPhoto(i + 1, of: post); dragX = 0; axis = nil }
                } else if dragX > 60, i > 0 {
                    withAnimation(snap) { feed.showPhoto(i - 1, of: post); dragX = 0; axis = nil }
                } else if i == n - 1, dragX < -80 {
                    finishReveal(post)
                } else {
                    withAnimation(snap) { dragX = 0; axis = nil; reveal = 0 }
                }
            } else if dragX < -80 {
                finishReveal(post)
            } else {
                withAnimation(snap) { dragX = 0; axis = nil; reveal = 0 }
            }
            return
        }

        // A tap: wait briefly to tell a single tap (pause) from a double tap (like).
        let now = Date()
        if let lastTap, now.timeIntervalSince(lastTap) < 0.3 {
            tapTask?.cancel()
            self.lastTap = nil
            addBurst(at: value.location)
            feed.love(post)
        } else {
            lastTap = now
            tapTask = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                lastTap = nil
                feed.paused.toggle()
            }
        }
    }

    private func setReveal(_ amount: CGFloat, for post: Post) {
        if amount < 0, revealCreator == nil { revealCreator = post.creator }
        reveal = amount
        if amount == 0, revealCreator != nil { revealCreator = nil }
    }

    private func finishReveal(_ post: Post) {
        dragX = 0
        axis = nil
        onOpenProfile(post.creator)
    }

    private func addBurst(at point: CGPoint) {
        Haptics.pop()
        let burst = Burst(point: point, rotation: Double.random(in: -15...15))
        bursts.append(burst)
        Task {
            try? await Task.sleep(for: .milliseconds(950))
            bursts.removeAll { $0.id == burst.id }
        }
    }
}

struct Burst: Identifiable {
    let id = UUID()
    let point: CGPoint
    let rotation: Double
}

/// The heart that pops where the user double-tapped.
private struct BurstView: View {
    let burst: Burst
    @Environment(\.theme) private var theme

    private struct Frame {
        var scale = 0.3
        var opacity = 0.0
        var rise = 0.0
    }

    var body: some View {
        Image(.favorite)
            .font(.system(size: 92))
            .foregroundStyle(theme.media.accent)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            .keyframeAnimator(initialValue: Frame()) { view, f in
                view
                    .scaleEffect(f.scale)
                    .opacity(f.opacity)
                    .rotationEffect(.degrees(burst.rotation))
                    .offset(y: -f.rise)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.18, duration: 0.17)
                    CubicKeyframe(0.96, duration: 0.13)
                    CubicKeyframe(1.0, duration: 0.36)
                    CubicKeyframe(1.1, duration: 0.29)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.17)
                    LinearKeyframe(1, duration: 0.49)
                    LinearKeyframe(0, duration: 0.29)
                }
                KeyframeTrack(\.rise) {
                    LinearKeyframe(0, duration: 0.3)
                    CubicKeyframe(10, duration: 0.36)
                    CubicKeyframe(90, duration: 0.29)
                }
            }
            .position(burst.point)
    }
}

/// Time and scrub bar shown while holding a video.
private struct ScrubOverlay: View {
    let post: Post
    let progress: Double
    let topInset: CGFloat
    /// Height of the tab bar and home indicator over the bottom of the media.
    let bottomInset: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        let m = theme.media
        VStack {
            HStack(spacing: 6) {
                Image(.fastForward).font(.system(size: 16))
                Text("2× speed · slide to scrub").textStyle(theme.type.label)
            }
            .foregroundStyle(m.fg)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Capsule().fill(m.base.opacity(0.72)))
            .padding(.top, topInset + 60)

            Spacer()

            VStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text(Format.clock(progress * post.duration)).foregroundStyle(m.fg)
                    Text("/ \(Format.clock(post.duration))").foregroundStyle(m.fgMuted)
                }
                .textStyle(theme.type.clock)
                .monospacedDigit()
                .shadow(color: .black.opacity(0.6), radius: 3)

                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(m.fg.opacity(0.25))
                        Capsule().fill(m.accent).frame(width: g.size.width * progress)
                        Circle().fill(m.fg).frame(width: 18, height: 18)
                            .shadow(color: .black.opacity(0.4), radius: 3)
                            .offset(x: g.size.width * progress - 9)
                    }
                }
                .frame(height: 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, bottomInset + 24)
        }
    }
}

/// The feed with nothing to show.
private struct FeedMessage: View {
    let title: String
    let text: String
    let button: String
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Text(title).textStyle(theme.type.h1).foregroundStyle(theme.media.fg)
            Text(text)
                .textStyle(theme.type.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.media.fgMuted)
            Button(button, action: action)
                .buttonStyle(.ld(.primary, fullWidth: false))
                .tint(theme.colors.pri) // the tab bar's white would hide the text
                .padding(.top, 8)
        }
        .padding(.horizontal, 48)
    }
}

private struct EmptyFollowing: View {
    let browse: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Text("Nobody here yet").textStyle(theme.type.h1).foregroundStyle(theme.media.fg)
            Text("New videos from people who fit what you're looking for will show up here.")
                .textStyle(theme.type.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.media.fgMuted)
            Button("Refresh", action: browse)
                .buttonStyle(.ld(.primary, fullWidth: false))
                .tint(theme.colors.pri) // the tab bar's white would hide the text
                .padding(.top, 8)
        }
        .padding(.horizontal, 48)
    }
}
