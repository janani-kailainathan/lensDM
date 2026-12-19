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
    @State private var timer = false
    @State private var frontCamera = false
    @State private var sound: Sound?
    @State private var showSounds = false
    @State private var showPost = false
    @State private var filter: CameraFilter = .normal
    @State private var showFilters = false
    @State private var text: CameraText?
    @State private var editingText = false
    @State private var textDrag: CGSize = .zero

    private var limit: Double { if case let .seconds(s) = length { Double(s) } else { 0 } }
    private var hasTake: Bool { recorded > 0.5 || photosTaken > 0 }

    var body: some View {
        let m = theme.media
        NavigationStack {
            ZStack {
                theme.media.base.ignoresSafeArea()
                ZStack {
                    viewfinder
                    if flash {
                        RadialGradient(colors: [Color(hex: 0xFFFAF0, opacity: 0.28), .clear],
                                       center: UnitPoint(x: 0.5, y: 0.58), startRadius: 0, endRadius: 260)
                            .allowsHitTesting(false)
                    }
                }
                .modifier(filter)
                .ignoresSafeArea()

                if let text, !editingText { placedText(text) }
                overlays
                if editingText {
                    TextEditorOverlay(text: $text, isPresented: $editingText)
                        .transition(.opacity)
                }
            }
            .foregroundStyle(m.fg)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showPost) {
                NewPostView(mode: request.mode, source: request.source)
            }
            .sheet(isPresented: $showSounds) {
                SoundPickerSheet(selection: $sound)
                    .sheetThemed(themeStore.theme(.dark))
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
                .padding(.top, 120).padding(.bottom, 220)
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
                                .foregroundStyle(theme.media.fgMuted)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.media.panel.opacity(0.92)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.media.panelBorder, lineWidth: 1))
                    .padding(.leading, 16).padding(.trailing, 76).padding(.top, 130)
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
        return VStack(spacing: 0) {
            HStack {
                GlassCircleButton(icon: .close, label: "Close camera", iconSize: 18) { app.createRequest = nil }
                Spacer()
                soundPill
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 16)
            if let badge = modeBadge {
                Text(badge).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(m.onAccent)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(m.accent))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16).padding(.top, 10)
            }
            HStack {
                Spacer()
                tools
            }
            .padding(.trailing, 16)
            .padding(.top, 14)
            Spacer()
            VStack(spacing: 18) {
                if recording {
                    HStack(spacing: 6) {
                        Circle().fill(theme.media.fg).frame(width: 7, height: 7)
                            .phaseAnimator([1.0, 0.35]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.5) }
                        Text("\(Format.clock(recorded)) / \(Format.clock(limit))").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(theme.media.danger))
                }
                if showFilters { filterStrip.transition(.move(edge: .bottom).combined(with: .opacity)) }
                lengthPicker
                captureRow.frame(height: 84)
            }
            .padding(.bottom, 12)
        }
        .animation(.easeOut(duration: 0.2), value: showFilters)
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
                    Text(label).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                }
                .padding(.leading, 14).padding(.trailing, sound == nil ? 16 : 8)
                .frame(minHeight: 40)
            }
            .buttonStyle(.plain)
            if sound != nil {
                Button { sound = nil } label: {
                    Image(.close).font(.system(size: 13, weight: .semibold)).frame(width: 36, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove sound")
            }
        }
        .foregroundStyle(theme.media.fg)
        // Hugs the title, up to 210pt as in the design.
        .frame(maxWidth: 210)
        .fixedSize(horizontal: true, vertical: false)
        .glassEffect(.regular.interactive(), in: .capsule)
        .environment(\.colorScheme, .dark)
    }

    /// Two glass groups: camera (flip, flash, timer) and edits (text, filters).
    private var tools: some View {
        let on = theme.media.gold
        return VStack(spacing: 12) {
            VStack(spacing: 0) {
                toolButton(Icon.flipCamera.rawValue, "Flip camera") { withAnimation { frontCamera.toggle() } }
                    .rotationEffect(.degrees(frontCamera ? 180 : 0))
                toolButton(flash ? Icon.flashOn.rawValue : Icon.flashOff.rawValue, flash ? "Flash on" : "Flash off",
                           tint: flash ? on : theme.media.fg) { flash.toggle() }
                toolButton(Icon.timer.rawValue, timer ? "Timer, 3 seconds" : "Timer off", tint: timer ? on : theme.media.fg) { timer.toggle() }
                    .overlay(alignment: .bottomTrailing) {
                        if timer { Text("3").font(.system(size: 10, weight: .bold)).foregroundStyle(on).padding(.trailing, 5).padding(.bottom, 7) }
                    }
            }
            .glassEffect(.regular, in: .capsule)
            VStack(spacing: 0) {
                Button { editingText = true; showFilters = false } label: {
                    Text("Aa").font(.system(size: 21, weight: .semibold)).tracking(-0.4)
                        .foregroundStyle(text == nil ? theme.media.fg : on)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add text")
                toolButton("sparkles.rectangle.stack", filter == .normal ? "Filters" : "Filters, \(filter.label)",
                           tint: showFilters || filter != .normal ? on : theme.media.fg) { showFilters.toggle() }
            }
            .glassEffect(.regular, in: .capsule)
        }
        .environment(\.colorScheme, .dark)
    }

    private func toolButton(_ symbol: String, _ label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(tint ?? theme.media.fg)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var filterStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(CameraFilter.allCases) { f in
                    let on = f == filter
                    Button { filter = f } label: {
                        VStack(spacing: 6) {
                            Stripes(a: Color(hex: 0x6D4B3A), b: Color(hex: 0x2B3A55), width: 6)
                                .modifier(f)
                                .frame(width: 54, height: 54)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(on ? theme.media.fg : theme.media.fg.opacity(0.25), lineWidth: on ? 2 : 0.5).padding(on ? -3 : 0))
                            Text(f.label).font(.system(size: 12, weight: on ? .bold : .medium))
                                .foregroundStyle(on ? theme.media.fg : theme.media.fg.opacity(0.8))
                                .shadow(color: .black.opacity(0.5), radius: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(f.label)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private var lengthPicker: some View {
        let options: [(Length, String)] = [(.photo, "Photo"), (.seconds(15), "15s"), (.seconds(30), "30s"), (.seconds(60), "60s")]
        return HStack(spacing: 2) {
            ForEach(options, id: \.1) { value, label in
                let on = length == value
                Button {
                    guard !recording else { return }
                    length = value
                    if value == .photo { recorded = 0 } else { photosTaken = 0; recorded = min(recorded, limit) }
                } label: {
                    Text(label)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? theme.media.base : theme.media.fg)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(on ? theme.media.fg : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capture mode")
    }

    private var captureRow: some View {
        let m = theme.media
        let photo = length == .photo
        let fraction = limit > 0 ? recorded / limit : 0
        return ZStack {
            Button(action: capture) {
                // As in the design: an 84pt white ring that fills blue as
                // you record, a black gap, then the button.
                ZStack {
                    Circle().fill(m.fg.opacity(0.92))
                    if !photo {
                        PieSlice(fraction: fraction).fill(m.accent)
                    }
                    Circle().fill(m.base).frame(width: 74, height: 74)
                    RoundedRectangle(cornerRadius: recording ? 8 : 34, style: .continuous)
                        .fill(photo ? m.fg : m.accent)
                        .frame(width: recording ? 30 : 68, height: recording ? 30 : 68)
                        .animation(.smooth(duration: 0.22), value: recording)
                }
                .frame(width: 84, height: 84)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(photo ? "Take photo" : (recording ? "Stop recording" : "Start recording"))

            HStack {
                if hasTake && !recording {
                    Button { recorded = 0; photosTaken = 0 } label: {
                        Image(.backspace).font(.system(size: 20)).frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Discard")
                } else if !recording {
                    Button { app.showToast("Gallery upload is not built yet") } label: {
                        LinearGradient(stops: [.init(color: theme.media.gold, location: 0), .init(color: theme.media.gold, location: 0.3),
                                               .init(color: theme.media.accent, location: 0.3), .init(color: theme.media.accent, location: 1)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.media.fg, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Upload from gallery")
                }
                Spacer()
                if hasTake && !recording {
                    Button { showPost = true } label: {
                        Image(.check).font(.system(size: 22, weight: .bold)).foregroundStyle(m.onAccent)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(m.accent))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next")
                }
            }
            .padding(.horizontal, 40)
            .environment(\.colorScheme, .dark)
        }
    }

    // MARK: Text

    private func placedText(_ t: CameraText) -> some View {
        GeometryReader { geo in
            CameraTextLabel(text: t)
                .position(x: geo.size.width * t.x + textDrag.width, y: geo.size.height * t.y + textDrag.height)
                .gesture(
                    DragGesture()
                        .onChanged { textDrag = $0.translation }
                        .onEnded { v in
                            var moved = t
                            moved.x = min(max(t.x + v.translation.width / geo.size.width, 0.08), 0.92)
                            moved.y = min(max(t.y + v.translation.height / geo.size.height, 0.12), 0.82)
                            text = moved
                            textDrag = .zero
                        }
                )
                .onTapGesture { editingText = true }
                .accessibilityLabel("Text: \(t.text). Tap to edit, drag to move")
                .accessibilityAddTraits(.isButton)
        }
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

/// The recorded part of the shutter ring: a slice from 12 o'clock.
nonisolated private struct PieSlice: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        p.move(to: c)
        p.addArc(center: c, radius: min(rect.width, rect.height) / 2,
                 startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * min(max(fraction, 0), 1)), clockwise: false)
        p.closeSubpath()
        return p
    }
}
