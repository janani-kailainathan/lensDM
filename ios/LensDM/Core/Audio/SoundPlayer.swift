import AVFoundation
import SwiftUI

/// Plays the sound of the post on screen, again and again. It obeys the silent
/// switch, and stays quiet while the person listens to something else.
@Observable
final class SoundPlayer {
    /// For every post, until it is changed.
    var isMuted = UserDefaults.standard.bool(forKey: "soundMuted") {
        didSet {
            UserDefaults.standard.set(isMuted, forKey: "soundMuted")
            update()
        }
    }
    /// Sound is really coming out.
    private(set) var isPlaying = false

    /// The screen whose sound it is, so that one going away can't stop the next one's.
    private var owner: UUID?
    private var url: URL?
    @ObservationIgnored private var player: AVQueuePlayer?
    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private var status: NSKeyValueObservation?

    func play(_ url: URL, for owner: UUID) {
        self.owner = owner
        if self.url != url {
            unload()
            self.url = url
        }
        update()
    }

    func stop(for owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        update()
    }

    private func update() {
        guard let url, owner != nil, !isMuted else {
            player?.pause()
            return
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient)
        guard !session.secondaryAudioShouldBeSilencedHint else { return }
        if player == nil {
            let new = AVQueuePlayer()
            looper = AVPlayerLooper(player: new, templateItem: AVPlayerItem(url: url))
            status = new.observe(\.timeControlStatus) { [weak self] player, _ in
                let playing = player.timeControlStatus == .playing
                Task { @MainActor in self?.isPlaying = playing }
            }
            player = new
        }
        player?.play()
    }

    private func unload() {
        player?.pause()
        (status, looper, player) = (nil, nil, nil)
        isPlaying = false
    }
}

extension View {
    /// Plays this sound while the view is on screen, the app is open and
    /// `active` is true.
    func playsSound(_ url: URL?, while active: Bool = true) -> some View {
        modifier(PlaysSound(url: url, active: active))
    }
}

private struct PlaysSound: ViewModifier {
    let url: URL?
    let active: Bool
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var id = UUID()
    @State private var isShown = false

    func body(content: Content) -> some View {
        let now = isShown && active && phase == .active ? url : nil
        content
            .onAppear { isShown = true }
            .onDisappear {
                isShown = false
                app.sound.stop(for: id)
            }
            .onChange(of: now) { _, url in
                if let url { app.sound.play(url, for: id) } else { app.sound.stop(for: id) }
            }
    }
}
