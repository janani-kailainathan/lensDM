import AVFoundation
import SwiftUI

/// Records one sound for a post, and plays it back.
@Observable
final class SoundRecorder: NSObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    static let limit: TimeInterval = 60

    enum State: Equatable { case empty, recording, recorded }

    private(set) var state = State.empty
    /// Of the recording, also while it is made.
    private(set) var seconds: TimeInterval = 0
    /// How loud it is now, 0 to 1.
    private(set) var level = 0.0
    private(set) var isPlaying = false

    private let file = FileManager.default.temporaryDirectory.appending(path: "sound-\(UUID().uuidString).m4a")
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    /// Tests record silence, so they need no microphone.
    private static var isTest: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "ldSilence")
        #else
        false
        #endif
    }

    static func allowed() async -> Bool { isTest ? true : await AVAudioApplication.requestRecordPermission() }

    func start() throws {
        stopPlaying()
        let session = AVAudioSession.sharedInstance()
        if !Self.isTest {
            try session.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let new = try AVAudioRecorder(url: file, settings: Self.format)
            new.delegate = self
            new.isMeteringEnabled = true
            guard new.record(forDuration: Self.limit) else { throw CocoaError(.fileWriteUnknown) }
            recorder = new
        }
        (state, seconds, level) = (.recording, 0, 0)
        let begin = Date.now
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, !Task.isCancelled, state == .recording else { return }
                seconds = min(recorder?.currentTime ?? Date.now.timeIntervalSince(begin), Self.limit)
                recorder?.updateMeters()
                level = recorder.map { pow(10, Double($0.averagePower(forChannel: 0)) / 40) } ?? 0
            }
        }
    }

    func stop() {
        guard state == .recording else { return }
        #if DEBUG
        if Self.isTest { try? writeSilence() }
        #endif
        recorder?.stop() // finishes the file, then calls the delegate
        finish()
    }

    private func finish() {
        guard state == .recording else { return }
        ticker?.cancel()
        recorder = nil
        level = 0
        // The file knows the exact length.
        seconds = (try? AVAudioPlayer(contentsOf: file))?.duration ?? 0
        state = seconds >= 0.5 ? .recorded : .empty
        release()
    }

    /// The recording, ready to send.
    func data() -> Data? { state == .recorded ? try? Data(contentsOf: file) : nil }

    /// Takes over the sound of a draft.
    func load(_ data: Data) {
        clear()
        guard (try? data.write(to: file)) != nil, let length = (try? AVAudioPlayer(contentsOf: file))?.duration, length > 0 else { return }
        (state, seconds) = (.recorded, length)
    }

    func togglePlaying() {
        if isPlaying { return stopPlaying() }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: file)
        player?.delegate = self
        isPlaying = player?.play() ?? false
    }

    func stopPlaying() {
        guard isPlaying else { return }
        player?.stop()
        player = nil
        isPlaying = false
        release()
    }

    /// Stops everything and forgets the recording.
    func clear() {
        ticker?.cancel()
        recorder?.stop()
        recorder = nil
        stopPlaying()
        (state, seconds, level) = (.empty, 0, 0)
        release()
        try? FileManager.default.removeItem(at: file)
    }

    /// Lets other apps go on with their music.
    private func release() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }

    /// Also at the limit, or when a call comes in.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.finish() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stopPlaying() }
    }

    /// A minute is about 0.7 MB.
    private static let format: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0,
                                                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000]

    #if DEBUG
    private func writeSilence() throws {
        try? FileManager.default.removeItem(at: file)
        let out = try AVAudioFile(forWriting: file, settings: Self.format)
        let frames = AVAudioFrameCount(44_100 * max(1, seconds))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: out.processingFormat, frameCapacity: frames) else { return }
        buffer.frameLength = frames // starts as zeros
        try out.write(from: buffer)
    }
    #endif
}

extension TimeInterval {
    /// 0:07
    var clock: String { Duration.seconds(self).formatted(.time(pattern: .minuteSecond)) }
}
