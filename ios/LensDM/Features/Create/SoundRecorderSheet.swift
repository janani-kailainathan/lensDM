import SwiftUI

/// Records a sound for a post. The recording stays in `recorder`.
struct SoundRecorderSheet: View {
    let recorder: SoundRecorder
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var kept = false

    var body: some View {
        let c = theme.colors, recording = recorder.state == .recording, recorded = recorder.state == .recorded
        NavigationStack {
            VStack(spacing: 28) {
                Text(recorder.seconds.clock)
                    .font(.system(size: 48, weight: .light)).monospacedDigit()
                    .foregroundStyle(c.fg)
                    .accessibilityLabel("Length")
                    .accessibilityValue(recorder.seconds.clock)
                Button {
                    Haptics.tap()
                    if recording {
                        recorder.stop()
                    } else if recorded {
                        recorder.togglePlaying()
                    } else {
                        do { try recorder.start() } catch { app.showToast(tr("Recording didn't start. Try again.")) }
                    }
                } label: {
                    Image(systemName: recording ? "stop.fill" : recorded ? (recorder.isPlaying ? "stop.fill" : "play.fill") : "mic.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(c.pfg)
                        .frame(width: 84, height: 84)
                        .background(Circle().fill(c.pri))
                        .background(Circle().fill(c.pri.opacity(0.25)).scaleEffect(1 + 0.6 * recorder.level))
                        .animation(.linear(duration: 0.06), value: recorder.level)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recording ? "Stop" : recorded ? (recorder.isPlaying ? "Stop" : "Play") : "Record")
                Text(recording ? "Recording…" : recorded ? "Listen before you use it." : "Record up to 1 minute of your own sound: your voice, or music you made.")
                    .textStyle(theme.type.label).foregroundStyle(c.mut)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 40, alignment: .top)
                HStack(spacing: 10) {
                    Button("Record again") { recorder.clear() }.buttonStyle(.ld(.tonal))
                    Button("Use sound") {
                        kept = true
                        dismiss()
                    }
                    .buttonStyle(.ld(.primary))
                }
                .opacity(recorded ? 1 : 0)
                .disabled(!recorded)
                .accessibilityHidden(!recorded)
            }
            .padding(.horizontal, 24)
            .frame(maxHeight: .infinity)
            .navigationTitle("Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large]) // large for big text
        .interactiveDismissDisabled(recorder.state != .empty)
        .onDisappear { if kept { recorder.stopPlaying() } else { recorder.clear() } }
    }
}
