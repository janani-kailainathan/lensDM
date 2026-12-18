import SwiftUI
import Observation

/// Blind date: 3-minute video calls with a random person who fits the
/// user's preferences. Lobby → finding someone → call → ended.
@Observable
final class BlindDateModel {
    enum Stage: Equatable { case lobby, searching, call, ended }

    static let callSeconds = 180
    static let prompts = [
        "What does a perfect Sunday look like for you?",
        "What would your family say is your best quality?",
        "Which place in Sri Lanka feels most like home?",
        "What do you hope married life feels like day to day?",
        "What is one thing you are learning right now?",
    ]

    private(set) var stage: Stage = .lobby
    /// Who's on the other side of the call.
    private(set) var partner: Creator?
    private(set) var secondsLeft = callSeconds
    var showsIceBreaker = false
    private(set) var promptIndex = 0
    private var queueIndex = 0
    private var task: Task<Void, Never>?

    var inRoom: Bool { stage != .lobby }
    var prompt: String { Self.prompts[promptIndex % Self.prompts.count] }

    /// Finds the next person and starts the call. `candidates` are people
    /// who fit the user's preferences; the backend will pick them later.
    func start(with candidates: [Creator]) {
        task?.cancel()
        guard !candidates.isEmpty else { return }
        partner = candidates[queueIndex % candidates.count]
        queueIndex += 1
        secondsLeft = Self.callSeconds
        promptIndex = Int.random(in: 0..<Self.prompts.count)
        withAnimation(.easeOut(duration: 0.25)) { stage = .searching }
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { stage = .call }
            while secondsLeft > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                secondsLeft -= 1
            }
            withAnimation(.easeOut(duration: 0.25)) { stage = .ended }
        }
    }

    func nextPrompt() { promptIndex += 1 }

    /// Hangs up: an ongoing call shows the end screen; searching goes back
    /// to the lobby.
    func end() {
        task?.cancel()
        withAnimation(.easeOut(duration: 0.25)) { stage = stage == .call ? .ended : .lobby }
    }

    func leave() {
        task?.cancel()
        withAnimation(.easeOut(duration: 0.25)) { stage = .lobby }
    }
}

/// Home › Blind date.
struct BlindDateView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private var model: BlindDateModel { app.blindDate }

    /// People who fit what the user is looking for.
    private var candidates: [Creator] {
        var seen = Set<String>()
        return app.feed.posts.map(\.creator)
            .filter { app.fitsPreference($0) && seen.insert($0.handle).inserted }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if model.inRoom {
                    BlindDateRoom(candidates: candidates, topInset: geo.safeAreaInsets.top)
                        .transition(.opacity)
                } else {
                    lobby(topInset: geo.safeAreaInsets.top)
                        .transition(.opacity)
                }
            }
            // Full-bleed, but read the status bar height first.
            .frame(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                   height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            .offset(x: -geo.safeAreaInsets.leading, y: -geo.safeAreaInsets.top)
        }
        .background(theme.media.base.ignoresSafeArea())
        .hidesTabBar()
        .task {
            guard app.debugJump == .blindcall else { return }
            app.debugJump = nil
            try? await Task.sleep(for: .seconds(1))
            model.start(with: candidates)
        }
        .onDisappear {
            if model.inRoom { model.leave() }
        }
    }

    private func lobby(topInset: CGFloat) -> some View {
        ZStack {
            // Night sky in the palette: a brand glow top left, a gold one
            // bottom right.
            theme.media.base
                .overlay {
                    RadialGradient(colors: [theme.media.accent.opacity(0.28), .clear], center: UnitPoint(x: 0.2, y: 0.1),
                                   startRadius: 0, endRadius: 420)
                }
                .overlay {
                    RadialGradient(colors: [theme.media.gold.opacity(0.16), .clear], center: UnitPoint(x: 0.9, y: 0.9),
                                   startRadius: 0, endRadius: 460)
                }
                .ignoresSafeArea()
            Starfield().ignoresSafeArea().accessibilityHidden(true)

            // As in the design: the orbit 81pt under the status bar, the
            // title block 138pt above the bottom, the button 22pt above it.
            VStack(spacing: 0) {
                SolarSystem()
                    .frame(width: 260, height: 260)
                    .padding(.top, topInset + 81)
                    .accessibilityHidden(true)
                Spacer(minLength: 16)
                VStack(spacing: 16) {
                    VStack(spacing: 10) {
                        Text("Meet face to face")
                            .font(.system(size: 30, weight: .bold)).tracking(-0.3)
                            .accessibilityAddTraits(.isHeader)
                        Text("3-minute video calls with a random match")
                            .textStyle(theme.type.body)
                            .foregroundStyle(theme.media.fg.opacity(0.7))
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.media.fg)
                    .shadow(color: .black.opacity(0.9), radius: 12)
                    .padding(.horizontal, 32)
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            lobbyChip("timer", theme.media.gold, "3 minutes")
                            lobbyChip(Icon.verified.rawValue, theme.media.verified, "ID-verified")
                        }
                        lobbyChip("forward.end.fill", theme.media.fg, "Skip anytime")
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.bottom, 138)
            }
            .frame(maxWidth: .infinity)

            Button { model.start(with: candidates) } label: {
                Label("Start a blind date", systemImage: "video.fill")
                    .textStyle(theme.type.bodyStrong)
                    .foregroundStyle(theme.media.onAccent)
                    .frame(width: 240, height: 52)
                    .background(Capsule().fill(theme.media.accent))
                    .shadow(color: theme.media.accent.opacity(0.4), radius: 12, y: 8)
            }
            .buttonStyle(.plain)
            .disabled(candidates.isEmpty)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 22)
        }
    }

    private func lobbyChip(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(tint)
            Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.media.fg)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
    }
}

/// The call: them on top, you below, controls at the bottom.
private struct BlindDateRoom: View {
    let candidates: [Creator]
    /// The status bar height: the report and heart buttons line up with
    /// the Blind date / For You switch under it.
    let topInset: CGFloat
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private var model: BlindDateModel { app.blindDate }

    var body: some View {
        VStack(spacing: 2) {
            them.frame(maxHeight: .infinity)
            you.frame(maxHeight: .infinity)
        }
        .background(theme.media.base)
        .overlay {
            if model.stage == .ended { endScreen.transition(.opacity) }
        }
    }

    // MARK: Them

    private var them: some View {
        let partner = model.partner
        let tint = partner.map { (Color(hex: $0.tint.a), Color(hex: $0.tint.b)) } ?? (.gray, .black)
        let searching = model.stage == .searching
        return ZStack {
            ZStack {
                tint.0
                RadialGradient(colors: [tint.1.opacity(0.9), .clear], center: UnitPoint(x: 0.5, y: 0.45),
                               startRadius: 0, endRadius: 200)
                RadialGradient(colors: [tint.0, .clear], center: .bottom, startRadius: 0, endRadius: 300)
                Image(systemName: "person.fill")
                    .font(.system(size: 150))
                    .foregroundStyle(.white.opacity(0.12))
                    .offset(y: 40)
            }
            .blur(radius: searching ? 40 : 0)
            .animation(.easeOut(duration: 0.8), value: searching)
            .clipped()

            if searching {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large).tint(theme.media.fg)
                    Text("Finding a good match…").textStyle(theme.type.h3)
                    Text("Checking porondam and preferences").textStyle(theme.type.footnote).opacity(0.7)
                }
                .foregroundStyle(theme.media.fg)
                .padding(.top, 40)
            }

            if model.stage == .call || model.stage == .ended {
                VStack {
                    HStack {
                        GlassCircleButton(icon: .flag, label: "Report", size: 48, iconSize: 20) { report() }
                        Spacer()
                        heartButton
                    }
                    .padding(.horizontal, 4)
                    Spacer()
                    HStack(spacing: 6) {
                        if let partner, let r = app.feed.report(for: partner) {
                            roomChip(VennGlyph(lineWidth: 1.3).foregroundStyle(theme.media.verified).frame(width: 15, height: 10),
                                     "\(r.percent)% match")
                            roomChip(Image(systemName: "cloud.moon.fill").font(.system(size: 11)).foregroundStyle(theme.media.gold),
                                     r.facts.isTamil ? "Thirukanitham \(r.poruthamTotal)/10" : "Porondam \(r.porondamTotal)/20")
                        }
                        Spacer()
                        roomChip(Image(systemName: "timer").font(.system(size: 11)), Format.clock(Double(model.secondsLeft)))
                            .foregroundStyle(model.secondsLeft <= 30 ? theme.media.danger : theme.media.fg)
                            .accessibilityLabel("\(model.secondsLeft) seconds left")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, topInset + 2)
                .padding(.bottom, 12)
            }
        }
    }

    private var heartButton: some View {
        let sent = model.partner.map { app.interestState(with: $0) != .none } ?? false
        return GlassCircleButton(icon: .favorite, label: sent ? "Interest sent" : "Send interest", size: 48, iconSize: 22,
                                 tint: sent ? theme.media.accent : nil) {
            guard let partner = model.partner else { return }
            if sent {
                app.showToast("Interest already sent")
            } else {
                Haptics.success()
                app.toggleInterest(partner)
                app.showToast("Interest sent. If they accept, you'll get a chat after the call")
            }
        }
        .symbolEffect(.bounce, value: sent)
    }

    private func roomChip(_ icon: some View, _ text: String) -> some View {
        HStack(spacing: 4) {
            icon
            Text(text).font(.system(size: 12, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
    }

    // MARK: You

    private var you: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                Color(hex: 0x1A1A22)
                RadialGradient(colors: [Color(hex: 0x6D4B3A), .clear], center: UnitPoint(x: 0.5, y: 0.42),
                               startRadius: 0, endRadius: 190)
                RadialGradient(colors: [Color(hex: 0x2B3A55), .clear], center: .bottom, startRadius: 0, endRadius: 260)
            }
            .clipped()

            Text("You")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.media.fg)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .glassEffect(.regular, in: .capsule)
                .environment(\.colorScheme, .dark)
                .padding(12)

            if model.stage == .call && model.showsIceBreaker {
                Button { model.nextPrompt() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ice-breaker").textStyle(theme.type.badge).foregroundStyle(theme.media.fg.opacity(0.65))
                        Text(model.prompt).textStyle(theme.type.label).fontWeight(.medium).foregroundStyle(theme.media.fg)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 18))
                    .environment(\.colorScheme, .dark)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows another question")
                .padding(.horizontal, 16)
                .padding(.top, 44)
                .transition(.opacity)
            }

            controls
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 34)
        }
    }

    private var controls: some View {
        HStack {
            GlassCircleButton(icon: .snowflake, label: "Ice-breaker question", size: 48, iconSize: 22,
                              tint: model.showsIceBreaker ? theme.media.fg.opacity(0.9) : nil) {
                withAnimation(.easeOut(duration: 0.2)) { model.showsIceBreaker.toggle() }
            }
            .foregroundStyle(model.showsIceBreaker ? theme.media.base : theme.media.fg)
            Spacer()
            Button { model.start(with: candidates) } label: {
                Label("Next", systemImage: "forward.end.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.media.base)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(Capsule().fill(theme.media.fg))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next person")
            Spacer()
            Button { model.end() } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(theme.media.base)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(theme.media.danger))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End blind date")
        }
        .padding(.horizontal, 24)
    }

    // MARK: End

    private var endScreen: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            theme.media.base.opacity(0.6)
            VStack(spacing: 12) {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(theme.media.base)
                    .frame(width: 88, height: 88)
                    .background(Circle().fill(theme.media.danger))
                    .overlay(Circle().stroke(theme.media.fg, lineWidth: 4))
                    .rotationEffect(.degrees(-8))
                    .shadow(color: theme.media.danger.opacity(0.45), radius: 15, y: 10)
                    .accessibilityHidden(true)
                Text("Blind date ended").font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(endMessage).textStyle(theme.type.label).foregroundStyle(theme.media.fg.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(theme.media.fg)
            .padding(.horizontal, 32)
            Button { model.leave() } label: {
                Image(.close).font(.system(size: 22, weight: .medium)).foregroundStyle(theme.media.fg)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .environment(\.colorScheme, .dark)
            .accessibilityLabel("Close")
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 34)
        }
        .ignoresSafeArea()
    }

    private var endMessage: String {
        guard let partner = model.partner else { return "No more blind dates available at the moment." }
        switch app.interestState(with: partner) {
        case .none: return "No more blind dates available at the moment."
        case .accepted: return "You both said yes. Say hello in Inbox."
        default: return "We'll let you know if \(partner.firstName) says yes too."
        }
    }

    private func report() {
        app.showToast("Reported. Thanks for keeping LensDM safe")
        model.start(with: candidates)
    }
}

// MARK: - Lobby art

/// Twinkling stars.
private struct Starfield: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Star { let x, y, d, speed, phase: Double; let color: Color }

    private static let stars: [Star] = (0..<150).map { i in
        func rnd(_ k: Double) -> Double {
            let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453
            return v - floor(v)
        }
        let colors: [Color] = [.white, .white, .white, Color(hex: 0xCFE3FF), Color(hex: 0xD9C9FF), Color(hex: 0xFFE3C2)]
        let d = rnd(3) < 0.85 ? 0.8 + rnd(4) : 1.8 + rnd(4)
        return Star(x: rnd(1), y: rnd(2), d: d, speed: 1 / (1.6 + rnd(6) * 3), phase: rnd(7) * 3,
                    color: colors[Int(rnd(5) * Double(colors.count)) % colors.count])
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                for s in Self.stars {
                    let o = reduceMotion ? 0.7 : 0.15 + 0.85 * (0.5 + 0.5 * sin((t + s.phase) * .pi * s.speed))
                    let rect = CGRect(x: s.x * size.width, y: s.y * size.height, width: s.d, height: s.d)
                    var star = context
                    star.opacity = o
                    if s.d > 1.8 {
                        // A soft glow for the brighter stars.
                        star.fill(Path(ellipseIn: rect.insetBy(dx: -1.5, dy: -1.5)), with: .color(s.color.opacity(0.25)))
                    }
                    star.fill(Path(ellipseIn: rect), with: .color(s.color))
                }
            }
        }
    }
}

/// Planets orbiting a glowing video camera. Laid out as a 260pt square;
/// the outer planets orbit beyond it, so it draws in a larger canvas that
/// is not clipped.
private struct SolarSystem: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Planet {
        let radius, period, start, size: Double
        let colors: [Color]
        var ring: (width: Double, line: Double, angle: Double, color: Color)? = nil
    }

    private static let planets: [Planet] = [
        Planet(radius: 42, period: 14, start: 30, size: 6, colors: [Color(hex: 0xFFFFFF, opacity: 0.33), Color(hex: 0xA9A9A9)]),
        Planet(radius: 60, period: 24, start: 200, size: 10, colors: [Color(hex: 0xFFF1C9), Color(hex: 0xE8C27A), Color(hex: 0xB98A3E)]),
        Planet(radius: 80, period: 36, start: 120, size: 11, colors: [Color(hex: 0x5FA8FF), Color(hex: 0x2563EB)]),
        Planet(radius: 100, period: 56, start: 320, size: 8, colors: [Color(hex: 0xFFB08A), Color(hex: 0xD4552B), Color(hex: 0x7A2610)]),
        Planet(radius: 118, period: 80, start: 250, size: 4, colors: [Color(hex: 0xB5B5BA), Color(hex: 0x8E8E93)]),
        Planet(radius: 152, period: 130, start: 70, size: 28, colors: [Color(hex: 0xEFDDBA), Color(hex: 0xD2A46E), Color(hex: 0xA8704B)]),
        Planet(radius: 190, period: 190, start: 165, size: 22, colors: [Color(hex: 0xFFF6DA), Color(hex: 0xE3C58A), Color(hex: 0xA88A4E)],
               ring: (width: 0.7, line: 3, angle: -22, color: Color(hex: 0xE8D3A3, opacity: 0.8))),
        Planet(radius: 224, period: 260, start: 290, size: 15, colors: [Color(hex: 0xE6FBFD), Color(hex: 0x9FE3E8), Color(hex: 0x4C9BA3)],
               ring: (width: 0.3, line: 1, angle: 80, color: Color(hex: 0xBFF1F5, opacity: 0.67))),
        Planet(radius: 256, period: 320, start: 20, size: 15, colors: [Color(hex: 0xB8CCFF), Color(hex: 0x3F6FD8), Color(hex: 0x1C3478)]),
        Planet(radius: 284, period: 400, start: 230, size: 4, colors: [Color(hex: 0xE5D6C6), Color(hex: 0xC9B29B)]),
    ]

    /// The asteroid belt: 46 small grey rocks at 128pt.
    private static let belt: [(angle: Double, size: Double, offset: Double)] = (0..<46).map { k in
        let v = sin(Double(k) * 91.7) * 43758.5
        let f = v - floor(v)
        return (Double(k) * 360 / 46 + f * 6, 1.5 + f * 1.5, ((f - 0.5) * 10).rounded())
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                // Pulse rings around the sun.
                for k in 0..<2 {
                    let p = ((t / 20) + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                    let r = 30 + p * 200
                    var pulse = context
                    pulse.opacity = max(0, 0.7 * (1 - p * 3.3))
                    pulse.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                 with: .color(Color(red: 1, green: 0.75, blue: 0.35, opacity: 0.55)), lineWidth: 1.5)
                }
                // Asteroid belt.
                let beltTurn = t * 360 / 110
                for rock in Self.belt {
                    let a = (rock.angle + beltTurn) * .pi / 180
                    let r = 128 + rock.offset
                    let pt = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    context.fill(Path(ellipseIn: CGRect(x: pt.x - rock.size / 2, y: pt.y - rock.size / 2,
                                                        width: rock.size, height: rock.size)),
                                 with: .color(Color(hex: 0x8E8E93)))
                }
                for p in Self.planets {
                    let a = (p.start + t * 360 / p.period) * .pi / 180
                    let pt = CGPoint(x: c.x + cos(a) * p.radius, y: c.y + sin(a) * p.radius)
                    let rect = CGRect(x: pt.x - p.size / 2, y: pt.y - p.size / 2, width: p.size, height: p.size)
                    // Glow, body, then a shadow on the side away from the light.
                    var glow = context
                    glow.addFilter(.blur(radius: max(1.5, p.size / 4)))
                    glow.fill(Path(ellipseIn: rect), with: .color((p.colors.dropFirst().first ?? p.colors[0]).opacity(0.33)))
                    context.fill(Path(ellipseIn: rect),
                                 with: .radialGradient(Gradient(colors: p.colors),
                                                       center: CGPoint(x: rect.minX + p.size * 0.32, y: rect.minY + p.size * 0.3),
                                                       startRadius: 0, endRadius: p.size))
                    context.fill(Path(ellipseIn: rect),
                                 with: .radialGradient(Gradient(colors: [.clear, .clear, .black.opacity(0.55)]),
                                                       center: CGPoint(x: rect.minX + p.size * 0.35, y: rect.minY + p.size * 0.35),
                                                       startRadius: 0, endRadius: p.size * 0.8))
                    if let ring = p.ring {
                        var r = context
                        r.translateBy(x: pt.x, y: pt.y)
                        r.rotate(by: .degrees(ring.angle))
                        let w = p.size * (1 + ring.width * 2)
                        r.stroke(Path(ellipseIn: CGRect(x: -w / 2, y: -p.size * 0.1, width: w, height: p.size * 0.2)),
                                 with: .color(ring.color), lineWidth: ring.line)
                    }
                }
            }
            .frame(width: 620, height: 620)
        }
        .frame(width: 260, height: 260)
        .overlay {
            Image(systemName: "video.fill")
                .font(.system(size: 40))
                .foregroundStyle(
                    RadialGradient(colors: [Color(hex: 0xFFF7D1), Color(hex: 0xFFD45A), Color(hex: 0xFF9F0A), Color(hex: 0xE8650A)],
                                   center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: 40)
                )
                .shadow(color: Color(hex: 0xFFBE46).opacity(0.8), radius: 8)
                .shadow(color: Color(hex: 0xFF9628).opacity(0.45), radius: 24)
        }
        .allowsHitTesting(false)
    }
}
