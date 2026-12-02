import SwiftUI

/// The camera: record a 15/30/60-second video or take photos, optionally as a
/// duet, stitch or green screen of another post.
///
/// The viewfinder is a placeholder for now; the AVFoundation camera (and its
/// filters) replaces `viewfinder` without changing the controls around it.
struct CreateView: View {
    let request: CreateRequest

    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    private enum Length: Hashable { case seconds(Int), photo }

    @State private var length: Length = .seconds(60)
    @State private var recording = false
    @State private var recorded: Double = 0
    @State private var photosTaken = 0
    @State private var flash = false
    @State private var micOff = false
    @State private var beauty = true
    @State private var frontCamera = false
    @State private var sound: Sound?
    @State private var showSounds = false
    @State private var showPost = false

    private var limit: Double { if case let .seconds(s) = length { Double(s) } else { 0 } }
    private var hasTake: Bool { recorded > 0.5 || photosTaken > 0 }

    var body: some View {
        let m = theme.media
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    ZStack {
                        viewfinder
                        if flash {
                            RadialGradient(colors: [Color(hex: 0xFFFAF0, opacity: 0.28), .clear],
                                           center: UnitPoint(x: 0.5, y: 0.58), startRadius: 0, endRadius: 260)
                                .allowsHitTesting(false)
                        }
                        overlays
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))

                    bottomBar.frame(height: 72)
                }
            }
            .foregroundStyle(m.fg)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showPost) {
                NewPostView(mode: request.mode, source: request.source)
            }
            .sheet(isPresented: $showSounds) {
                SoundPickerSheet(selection: $sound)
                    .themed(themeStore.theme(.light))
            }
            .task(id: recording) { await record() }
            .task {
                guard app.debugJump == .post else { return }
                app.debugJump = nil
                recorded = 12
                try? await Task.sleep(for: .milliseconds(400))
                showPost = true
            }
        }
    }

    // MARK: Viewfinder

    @ViewBuilder
    private var viewfinder: some View {
        let cameraLabel = frontCamera ? "front camera" : "camera view"
        let source = request.source
        let srcTint = source.map { Color(hex: $0.creator.tint.a) } ?? .clear
        let srcTintB = source.map { Color(hex: $0.creator.tint.b) } ?? .clear
        switch request.mode {
        case .normal:
            Stripes(a: Color(hex: 0x1F1A18), b: Color(hex: 0x1A1614)).overlay { PlaceholderLabel(text: cameraLabel) }
        case .duet:
            ZStack {
                Color(hex: 0x0F0D0C)
                HStack(spacing: 2) {
                    Stripes(a: srcTint, b: srcTintB).overlay {
                        Text("@\(source?.creator.handle ?? "")\noriginal").textStyle(theme.type.mono)
                            .multilineTextAlignment(.center).foregroundStyle(theme.media.fg.opacity(0.65))
                    }
                    Stripes(a: Color(hex: 0x1F1A18), b: Color(hex: 0x1A1614)).overlay {
                        Text("your\ncamera").textStyle(theme.type.mono)
                            .multilineTextAlignment(.center).foregroundStyle(theme.media.fg.opacity(0.65))
                    }
                }
                .padding(.top, 80).padding(.bottom, 200)
            }
        case .stitch:
            Stripes(a: Color(hex: 0x1F1A18), b: Color(hex: 0x1A1614))
                .overlay { PlaceholderLabel(text: "your camera") }
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 12) {
                        Stripes(a: srcTint, b: srcTintB, width: 8).frame(width: 44, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Clip from @\(source?.creator.handle ?? "")").textStyle(theme.type.bodyMedium)
                            Text("0:00 – 0:05 plays first").textStyle(theme.type.label).monospacedDigit()
                                .foregroundStyle(Color(hex: 0xA89F96))
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.media.panel.opacity(0.92)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.media.panelBorder, lineWidth: 1))
                    .padding(.leading, 16).padding(.trailing, 76).padding(.top, 80)
                }
        case .green:
            Stripes(a: srcTint, b: srcTintB)
                .overlay(alignment: .bottom) {
                    UnevenRoundedRectangle(topLeadingRadius: 85, bottomLeadingRadius: 16, bottomTrailingRadius: 16, topTrailingRadius: 85)
                        .strokeBorder(theme.media.fg.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: 170, height: 240)
                        .overlay {
                            Text("you, cut out\nover the video").textStyle(theme.type.mono)
                                .multilineTextAlignment(.center).foregroundStyle(theme.media.fg.opacity(0.65))
                        }
                        .padding(.bottom, 200)
                }
        }
    }

    // MARK: Controls over the viewfinder

    private var overlays: some View {
        let m = theme.media
        return ZStack {
            // Close
            VStack {
                HStack {
                    Button { app.createRequest = nil } label: {
                        Image(.close).font(.system(size: 26)).frame(width: 48, height: 48)
                            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close camera")
                    Spacer()
                }
                .padding(.leading, 10).padding(.top, 14)
                if let badge = modeBadge {
                    Text(badge).textStyle(theme.type.badge)
                        .foregroundStyle(m.onAccent)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(m.accent))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 16).padding(.top, 8)
                }
                Spacer()
            }

            // Sound pill
            VStack {
                soundPill.padding(.top, 18)
                Spacer()
            }

            // Tools
            VStack {
                tools.padding(.top, 14).padding(.trailing, 6)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)

            // Capture
            VStack(spacing: 16) {
                Spacer()
                if recording {
                    HStack(spacing: 6) {
                        Circle().fill(m.danger).frame(width: 8, height: 8)
                            .phaseAnimator([1.0, 0.35]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.5) }
                        Text("\(Format.clock(recorded)) / \(Format.clock(limit))").textStyle(theme.type.bodyMedium).monospacedDigit()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(m.base.opacity(0.6)))
                }
                lengthPicker
                captureRow.frame(height: 92)
            }
            .padding(.bottom, 22)
        }
    }

    private var modeBadge: String? {
        switch request.mode {
        case .normal: nil
        case .duet: "Duet · @\(request.source?.creator.handle ?? "")"
        case .stitch: "Stitch"
        case .green: "Green screen"
        }
    }

    private var soundPill: some View {
        let label = sound?.title ?? (request.mode == .normal ? "Add sound" : (request.source?.sound.components(separatedBy: " · ").first ?? "Add sound"))
        return HStack(spacing: 0) {
            Button { recording = false; showSounds = true } label: {
                HStack(spacing: 6) {
                    Image(.musicNote).font(.system(size: 15))
                    Text(label).textStyle(theme.type.labelStrong).lineLimit(1)
                }
                .padding(.leading, 16).padding(.trailing, sound == nil ? 18 : 12)
                .frame(maxWidth: 190, minHeight: 42)
            }
            .buttonStyle(.plain)
            if sound != nil {
                Rectangle().fill(theme.media.fg.opacity(0.3)).frame(width: 1, height: 20)
                Button { sound = nil } label: {
                    Image(.close).font(.system(size: 16)).frame(width: 42, height: 42)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove sound")
            }
        }
        .background(Capsule().fill(.ultraThinMaterial).overlay(Capsule().fill(theme.media.base.opacity(0.35))))
    }

    private var tools: some View {
        let m = theme.media
        let items: [(Icon, String, Bool, Bool, () -> Void)] = [
            (.flipCamera, "Flip camera", false, false, { withAnimation { frontCamera.toggle() } }),
            (flash ? .flashOn : .flashOff, flash ? "Flash on" : "Flash off", false, false, { flash.toggle() }),
            (.timer, "Timer", false, true, { app.showToast("3 second countdown on") }),
            (.gridView, "Layout", false, false, { app.showToast("Layouts are not built yet") }),
            (micOff ? .micOff : .mic, micOff ? "Microphone off" : "Microphone on", false, false, { micOff.toggle() }),
            (.beauty, "Beauty", beauty, false, { beauty.toggle() }),
            (.expandMore, "More tools", false, false, { app.showToast("Speed, filters and more are not built yet") }),
        ]
        return VStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let (icon, label, on, divider, action) = item
                if divider {
                    Rectangle().fill(m.fg.opacity(0.45)).frame(width: 28, height: 1).padding(.vertical, 2)
                }
                Button(action: action) {
                    Image(icon)
                        .font(.system(size: 24, weight: .light))
                        .rotationEffect(.degrees(icon == .flipCamera && frontCamera ? 180 : 0))
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                        .frame(width: 48, height: 48)
                        .overlay(alignment: .bottomTrailing) {
                            if on {
                                Image(.check).font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(m.onAccent)
                                    .frame(width: 16, height: 16)
                                    .background(Circle().fill(m.accent))
                                    .offset(x: -6, y: -6)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
            }
        }
        .frame(width: 56)
    }

    private var lengthPicker: some View {
        let m = theme.media
        let options: [(Length, String)] = [(.seconds(60), "60s"), (.seconds(30), "30s"), (.seconds(15), "15s"), (.photo, "PHOTO")]
        return HStack(spacing: 10) {
            ForEach(options, id: \.1) { value, label in
                let on = length == value
                Button {
                    guard !recording else { return }
                    length = value
                    if value == .photo { recorded = 0 } else { photosTaken = 0; recorded = min(recorded, limit) }
                } label: {
                    Text(label)
                        .textStyle(theme.type.bodyStrong)
                        .foregroundStyle(on ? m.base : m.fg)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(on ? m.fg : .clear))
                        .shadow(color: on ? .clear : .black.opacity(0.45), radius: 2, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
    }

    private var captureRow: some View {
        let m = theme.media
        let photo = length == .photo
        let fraction = limit > 0 ? recorded / limit : 0
        return ZStack {
            Button(action: capture) {
                ZStack {
                    Circle().fill(photo ? AnyShapeStyle(m.fg) : AnyShapeStyle(AngularGradient(
                        stops: [.init(color: m.accent, location: 0), .init(color: m.accent, location: fraction),
                                .init(color: m.fg.opacity(0.92), location: fraction), .init(color: m.fg.opacity(0.92), location: 1)],
                        center: .center, startAngle: .degrees(-90), endAngle: .degrees(270))))
                    Circle().fill(Color(hex: 0x0F0D0C)).frame(width: 80, height: 80)
                    RoundedRectangle(cornerRadius: photo ? 34 : (recording ? 8 : 34), style: .continuous)
                        .fill(photo ? m.fg : m.accent)
                        .frame(width: photo || !recording ? 68 : 30, height: photo || !recording ? 68 : 30)
                        .animation(.smooth(duration: 0.22), value: recording)
                }
                .frame(width: 92, height: 92)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(photo ? "Take photo" : (recording ? "Stop recording" : "Start recording"))

            HStack {
                if hasTake && !recording {
                    Button { recorded = 0; photosTaken = 0 } label: {
                        Image(.backspace).font(.system(size: 20)).frame(width: 52, height: 52)
                            .background(Circle().fill(m.panel.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Discard")
                    .padding(.leading, 40)
                }
                Spacer()
                if hasTake && !recording {
                    Button { showPost = true } label: {
                        HStack(spacing: 4) {
                            Text("Next")
                            Image(.chevronRight).font(.system(size: 14, weight: .semibold))
                        }
                        .textStyle(theme.type.bodyMedium)
                        .foregroundStyle(m.onAccent)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(m.accent))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 24)
                }
            }
        }
    }

    private var bottomBar: some View {
        let m = theme.media
        return HStack(spacing: 14) {
            Button { app.showToast("Gallery upload is not built yet") } label: {
                LinearGradient(stops: [.init(color: m.gold, location: 0.3), .init(color: m.accent, location: 0.3),
                                       .init(color: m.accent, location: 0.62), .init(color: Color(hex: 0x8B1E3F), location: 0.62)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(m.fg, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Upload from gallery")

            Button { app.showToast("Effects are not built yet") } label: {
                HStack(spacing: 10) {
                    Image(.bookmarkFill).font(.system(size: 18)).foregroundStyle(m.gold)
                    Text("Favorite effects").textStyle(theme.type.bodyStrong)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Capsule().fill(m.panel))
            }
            .buttonStyle(.plain)

            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
    }

    // MARK: Actions

    private func capture() {
        if length == .photo {
            photosTaken += 1
            app.showToast("Photo \(photosTaken) taken")
            return
        }
        if !recording && recorded >= limit { recorded = 0 }
        recording.toggle()
    }

    private func record() async {
        guard recording else { return }
        while recording && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            guard recording else { break }
            recorded += 0.1
            if recorded >= limit {
                recorded = limit
                recording = false
            }
        }
    }
}
