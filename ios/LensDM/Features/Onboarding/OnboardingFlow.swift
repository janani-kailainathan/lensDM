import SwiftUI

/// Sign in, then five steps: language, about you, photos, horoscope and ID
/// check. The sample data has interests at the end and no photos. Always dark, like the welcome video wall it starts on.
struct OnboardingFlow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    private let stepCount = 5

    var body: some View {
        let step = app.onboardingStep
        ZStack {
            theme.colors.bg.ignoresSafeArea()
            if step == 0 {
                WelcomeStep()
                    .transition(.opacity)
            } else {
                NavigationStack {
                    Group {
                        switch step {
                        case 1: LanguageStep()
                        case 2: AboutYouStep()
                        case 3 where app.isLive: PhotosStep()
                        case 4 where app.isLive: HoroscopeStep()
                        case 5 where app.isLive: LiveIDCheck(inSheet: false) { app.finishOnboarding() }
                        case 3: HoroscopeStep()
                        case 4: IDCheckStep(inSheet: false) { app.nextOnboardingStep() }
                        default: InterestsStep()
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                    .id(step)
                    .background(theme.colors.bg.ignoresSafeArea())
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { progressToolbar(step) }
                }
            }
            if let stage = app.signUpStage {
                PhoneSignUp(stage: stage)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .tint(theme.colors.pri)
    }

    /// Back, the step's progress, and "n of 5", in the navigation bar.
    @ToolbarContentBuilder
    private func progressToolbar(_ step: Int) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Back", systemImage: Icon.back.rawValue) {
                // Back from the first step also ends a real sign-in.
                if step == 1, app.isLive {
                    Task { await app.signOut() }
                } else {
                    withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = max(0, step - 1) }
                }
            }
        }
        ToolbarItem(placement: .principal) {
            ProgressView(value: Double(step), total: Double(stepCount))
                .frame(width: 160)
                .animation(.easeOut(duration: 0.3), value: step)
                .accessibilityLabel("Step \(step) of \(stepCount)")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Text("\(step) of \(stepCount)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

extension AppModel {
    func nextOnboardingStep() {
        withAnimation(.smooth(duration: 0.3)) { onboardingStep += 1 }
    }
}

/// Large title and subtitle at the top of a step.
struct StepTitle: View {
    let title: String
    var subtitle: String? = nil
    @Environment(\.theme) private var theme
    @Environment(\.inNativeForm) private var inForm

    var body: some View {
        if inForm {
            // In a form: a row of its own with no background, above the sections.
            Section {
                text.listRowBackground(Color.clear)
            }
            .listSectionMargins(.horizontal, 4)
        } else {
            text
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .textStyle(theme.type.h1)
                .foregroundStyle(theme.colors.fg)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .textStyle(theme.type.body)
                    .foregroundStyle(theme.colors.mut)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Buttons pinned under a step.
    /// The step scrolls above them, not under them, as in the design.
    func stepButtons<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) {
            StepButtonBar(buttons: buttons())
        }
    }
}

/// The second button of a step, as in Apple's own setup: only text, but as tall
/// as the main button.
struct StepSecondaryButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body) // the system's, as in the main button
            .foregroundStyle(theme.colors.pri)
            .opacity(!isEnabled || configuration.isPressed ? 0.4 : 1)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == StepSecondaryButtonStyle {
    static var stepSecondary: Self { Self() }
}

private struct StepButtonBar<Buttons: View>: View {
    let buttons: Buttons
    @Environment(\.theme) private var theme
    /// Above the keyboard, the buttons would cover the next field.
    @State private var typing = false

    var body: some View {
        VStack(spacing: 4) {
            if !typing {
                VStack(spacing: 8) { buttons }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .background { if !typing { theme.colors.bg.ignoresSafeArea(edges: .bottom) } } // or the page shows behind the text button
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
}

/// One row of a grouped list: a label, an optional subtitle and a check.
struct CheckRow: View {
    let title: String
    var subtitle: String? = nil
    var language: AppLanguage? = nil
    let isOn: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.inNativeForm) private var inForm

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .textStyle(theme.type.body)
                        .environment(\.scriptLanguage, language ?? .english)
                        .foregroundStyle(theme.colors.fg)
                    if let subtitle {
                        Text(subtitle).textStyle(theme.type.footnote)
                            .foregroundStyle(theme.colors.mut)
                    }
                }
                Spacer()
                if isOn {
                    Image(.check)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.colors.pri)
                }
            }
            .padding(.vertical, inForm ? 0 : (subtitle == nil ? 10 : 11))
            .frame(minHeight: inForm ? nil : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle ?? "")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

// MARK: - Welcome

private struct WelcomeStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let m = theme.media
        ZStack(alignment: .top) {
            VideoWall(showsPeople: !app.isLive)
                .frame(height: 560)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            LinearGradient(stops: [
                .init(color: m.base.opacity(0.55), location: 0),
                .init(color: m.base.opacity(0), location: 0.18),
                .init(color: m.base.opacity(0), location: 0.34),
                .init(color: m.base.opacity(0.92), location: 0.58),
                .init(color: m.base, location: 0.68),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            HStack(spacing: 6) {
                VennGlyph(lineWidth: 1.8)
                    .foregroundStyle(theme.colors.pfg)
                    .frame(width: 19, height: 13)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.colors.pri))
                Text("LensDM").font(.system(size: 22, weight: .bold)).tracking(-0.44)
            }
            .foregroundStyle(m.fg)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Spacer(minLength: 0)
                    if !app.isLive { matchPill }
                    VStack(alignment: .leading, spacing: 8) {
                        // Balanced over two lines, as in the design.
                        Text("Meet your match,\nthen meet the family.")
                            .textStyle(theme.type.display)
                            .foregroundStyle(m.fg)
                        Text(app.isLive ? tr("Look for the verified mark: we have checked their ID. Compare your horoscopes by Vakya, Thirukanitham, astrology and numerology.")
                             : "Short videos from real, verified people. Porondam, thirukanitham and numerology checked for you.")
                            .textStyle(theme.type.body)
                            .foregroundStyle(m.fgMuted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if app.isLive { LaunchSignIn(terms: termsText).padding(.top, 6) } else { buttons.padding(.top, 6) }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
                .containerRelativeFrame(.vertical, alignment: .bottom) { h, _ in h }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        // The chosen option runs once the sheet has closed, so the welcome
        // screen isn't torn down underneath it.
        .sheet(isPresented: $showOtherOptions, onDismiss: {
            afterOptions?()
            afterOptions = nil
        }) {
            OtherSignInOptions { action in
                afterOptions = action
                showOtherOptions = false
            }
        }
    }

    @State private var showOtherOptions = false
    @State private var afterOptions: (() -> Void)?

    private var matchPill: some View {
        HStack(spacing: 10) {
            HStack(spacing: -8) {
                Avatar(initial: "S", tint: theme.avatarTint(0), size: 30).overlay(Circle().stroke(theme.media.base, lineWidth: 2))
                Avatar(initial: "N", tint: theme.avatarTint(1), size: 30).overlay(Circle().stroke(theme.media.base, lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("92% match").font(.system(size: 15, weight: .semibold))
                Text("Porondam 19/20 · Life path 7 & 9").font(.system(size: 12)).foregroundStyle(theme.media.fgMuted)
            }
            .foregroundStyle(theme.media.fg)
        }
        .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.2)) { app.signUpStage = .phone } } label: {
                Label("Continue with phone number", systemImage: Icon.smartphone.rawValue)
            }
            .buttonStyle(.ld(.primary, size: .large))

            // Apple, Google, Facebook, Instagram and browsing without an
            // account live in a sheet.
            Button { showOtherOptions = true } label: {
                Text("Other sign-in options")
                    .textStyle(theme.type.labelStrong)
                .foregroundStyle(theme.media.fg)
                .frame(minHeight: 44)
                .padding(.horizontal, 10)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Text(termsText)
                .textStyle(theme.type.caption)
                .fontWeight(.regular)
                .foregroundStyle(theme.media.fg.opacity(0.55))
                .tint(theme.media.fg.opacity(0.85))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, -8)
        }
    }
}

/// Signing in at launch: Apple and Google only. Both wait for their developer
/// accounts; until then, debug builds have a test sign-in.
private struct LaunchSignIn: View {
    let terms: AttributedString
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var asksName = false
    @State private var name = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 12) {
            // Apple's rules: white on dark backgrounds.
            Button { app.showToast("Apple sign-in is not set up yet") } label: {
                Label("Sign in with Apple", systemImage: Icon.apple.rawValue)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(.white)

            Button { app.showToast("Google sign-in is not set up yet") } label: {
                Label {
                    Text("Continue with Google")
                } icon: {
                    Image(.logoGoogle).resizable().scaledToFit().frame(width: 20, height: 20)
                }
                .foregroundStyle(theme.media.fg)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(theme.media.fg)

            #if DEBUG
            Button(busy ? "Signing in…" : "Test sign-in") { asksName = true }
                .buttonStyle(.borderless)
                .disabled(busy)
                .alert("Test sign-in", isPresented: $asksName) {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Cancel", role: .cancel) {}
                    Button("Sign in") {
                        busy = true
                        Task {
                            await app.signInForTesting(name: name)
                            busy = false
                        }
                    }
                } message: {
                    Text("The same name always opens the same account. Works only with the server on your Mac.")
                }
            #endif

            Text(terms)
                .textStyle(theme.type.caption)
                .foregroundStyle(theme.media.fg.opacity(0.55))
                .tint(theme.media.fg.opacity(0.85))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }
}

/// The sheet behind "Other sign-in options": Apple, then Google, Facebook
/// and Instagram, then looking around without an account.
private struct OtherSignInOptions: View {
    /// Closes the sheet, then runs the chosen option.
    let choose: (@escaping () -> Void) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 320
    @State private var barHeight: CGFloat = 56

    // A stock iOS sheet: inline navigation title, system close button,
    // the system's glass background and spacing, and system buttons. The
    // only change from the defaults is the tint, our brand red.
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                // Apple's rules: black on light backgrounds, white on dark.
                // A placeholder until real Sign in with Apple
                // (SignInWithAppleButton) is wired up.
                Button { choose(app.nextOnboardingStep) } label: {
                    Label("Sign in with Apple", systemImage: Icon.apple.rawValue)
                        .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(scheme == .dark ? Color.white : Color.black)

                ForEach([("Google", ImageResource.logoGoogle), ("Facebook", .logoFacebook), ("Instagram", .logoInstagram)],
                        id: \.0) { name, logo in
                    Button { choose(app.nextOnboardingStep) } label: {
                        Label {
                            Text("Continue with \(name)")
                        } icon: {
                            Image(logo).resizable().scaledToFit().frame(width: 20, height: 20)
                        }
                        // Neutral text, as sign-in providers ask, not the tint.
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity)
                    }
                    // Bordered rather than glass: glass buttons barely show on
                    // a glass sheet. Grey fill, as for iOS secondary buttons.
                    .buttonStyle(.bordered)
                    .tint(theme.colors.mut)
                }

                Button("Look around first") { choose(app.skipOnboarding) }
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .padding(.horizontal)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            // The title bar's height, so the sheet fits the bar plus the buttons.
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { barHeight = $0 }
            .navigationTitle("Other sign-in options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .tint(theme.colors.pri)
        .presentationDetents([.height(barHeight + contentHeight)])
    }
}

private extension WelcomeStep {
    /// Terms and Privacy Policy, underlined links.
    var termsText: AttributedString {
        let terms = AppConfig.websiteURL.appending(path: "terms").absoluteString
        let privacy = AppConfig.websiteURL.appending(path: "privacy").absoluteString
        let markdown = tr("By continuing you agree to the [Terms](\(terms)) and [Privacy Policy](\(privacy)).")
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        for run in text.runs where run.link != nil { text[run.range].underlineStyle = .single }
        return text
    }
}

/// Three columns of people's videos drifting slowly behind the welcome text.
private struct VideoWall: View {
    /// Names and scores of sample people. Without them it is only colours.
    let showsPeople: Bool
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Tile: Identifiable {
        let id: Int
        let height: CGFloat
        let creator: Creator
        let percent: Int?
    }

    private var columns: [[Tile]] {
        var seen = Set<String>()
        let people = MockData.posts.map(\.creator).filter { seen.insert($0.handle).inserted }
        return (0..<3).map { col in
            (0..<5).map { row in
                let creator = people[(col + row * 3) % people.count]
                let heights: [CGFloat] = [210, 170, 240, 190, 220]
                let showsMatch = creator.role == .bride && (col + row) % 2 == 0
                return Tile(id: col * 10 + row, height: heights[(col + row) % 5], creator: creator,
                            percent: showsMatch ? [92, 88, 84, 79][(col + row) % 4] : nil)
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(columns.enumerated()), id: \.offset) { i, tiles in
                VStack(spacing: 8) {
                    ForEach(tiles) { tile(for: $0) }
                }
                .offset(y: [0, -70, -30][i] + (drift ? (i == 1 ? 0 : -120) : (i == 1 ? -120 : 0)))
                .animation(reduceMotion ? nil : .easeInOut(duration: [26, 32, 29][i]).repeatForever(autoreverses: true),
                           value: drift)
            }
        }
        .padding(.horizontal, -10)
        .rotationEffect(.degrees(-6), anchor: UnitPoint(x: 0.5, y: 0.3))
        .scaleEffect(1.08, anchor: UnitPoint(x: 0.5, y: 0.3))
        .offset(y: -20)
        .onAppear { drift = true }
    }

    private func tile(for tile: Tile) -> some View {
        let a = Color(hex: tile.creator.tint.a)
        return RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [a, Color(hex: tile.creator.tint.b), Color(hex: 0x111114)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                RadialGradient(colors: [Color.white.opacity(0.22), .clear], center: UnitPoint(x: 0.25, y: 0.15),
                               startRadius: 0, endRadius: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .overlay(alignment: .bottomLeading) {
                if showsPeople { HStack(spacing: 5) {
                    Circle().fill(a).frame(width: 18, height: 18).overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1.5))
                    Text("@\(tile.creator.handle)").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(8) }
            }
            .overlay(alignment: .topTrailing) {
                if showsPeople, let p = tile.percent {
                    Text("\(p)%")
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(.black.opacity(0.45)))
                        .padding(8)
                }
            }
            .frame(height: tile.height)
    }
}

// MARK: - Phone sign-up

enum SignUpStage: Hashable { case phone, code }

private struct PhoneSignUp: View {
    let stage: SignUpStage
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var phone = ""
    @State private var code = ""
    @State private var sending = false
    @FocusState private var focus: Field?

    private enum Field { case phone, code }

    private var digits: String { phone.filter(\.isNumber) }
    private var phoneReady: Bool { digits.count >= 9 }
    private var pretty: String {
        let d = Array(digits)
        let groups = [d.prefix(2), d.dropFirst(2).prefix(3), d.dropFirst(5)]
        return "+94 " + groups.map { String($0) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    var body: some View {
        let c = theme.colors
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 24) {
                    if stage == .phone { phoneStep } else { codeStep }
                }
                .padding(.top, 20)
                .frame(maxHeight: .infinity, alignment: .top)

                if stage == .phone {
                    Button("Send code") { sendCode() }
                        .buttonStyle(.ld(.primary, size: .large, enabled: phoneReady && !sending))
                        .disabled(!phoneReady || sending)
                } else {
                    Button("Verify") { verify() }
                        .buttonStyle(.ld(.primary, size: .large, enabled: code.count == 6))
                        .disabled(code.count != 6)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            .background(c.bg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back", systemImage: Icon.back.rawValue) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            if stage == .code { code = ""; app.signUpStage = .phone } else { app.signUpStage = nil }
                        }
                    }
                }
            }
            // Once the navigation stack has laid out its fields.
            .task(id: stage) {
                try? await Task.sleep(for: .milliseconds(100))
                focus = stage == .phone ? .phone : .code
            }
        }
    }

    private var phoneStep: some View {
        let c = theme.colors
        return Group {
            StepTitle(title: "What's your number?", subtitle: "We'll text you a code to make sure it's you.")
            HStack(spacing: 8) {
                Button { app.showToast("Only Sri Lankan numbers for now") } label: {
                    HStack(spacing: 6) {
                        Text("🇱🇰")
                        Text("+94")
                        Image(.expandMore).font(.system(size: 13, weight: .semibold)).foregroundStyle(c.mut)
                    }
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(c.fg)
                    .padding(.horizontal, 14)
                    .frame(height: 56)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.card))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Country code, Sri Lanka plus 94")

                HStack {
                    TextField("77 123 4567", text: $phone)
                        .keyboardType(.numberPad)
                        .textContentType(.telephoneNumber)
                        .font(.system(size: 20, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(c.fg)
                        .focused($focus, equals: .phone)
                        .accessibilityLabel("Phone number")
                        .onChange(of: phone) { _, v in
                            let d = v.filter(\.isNumber)
                            if d.count > 10 { phone = String(d.prefix(10)) }
                        }
                    if !phone.isEmpty {
                        Button { phone = "" } label: {
                            Image(.close).font(.system(size: 11, weight: .bold)).foregroundStyle(c.mut)
                                .frame(width: 22, height: 22).background(Circle().fill(c.fill))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 56)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.card))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(focus == .phone ? c.pri : .clear, lineWidth: 2)
                }
            }
            Label("Your number is never shown on your profile or to matches.", systemImage: Icon.lock.rawValue)
                .textStyle(theme.type.footnote)
                .foregroundStyle(c.mut)
                .padding(.horizontal, 4)
                .padding(.top, -12)
        }
    }

    private var codeStep: some View {
        let c = theme.colors
        return Group {
            VStack(alignment: .leading, spacing: 8) {
                Text("Enter the code").textStyle(theme.type.h1).foregroundStyle(c.fg).accessibilityAddTraits(.isHeader)
                Text(sentTo)
                    .textStyle(theme.type.body).foregroundStyle(c.mut)
                    .environment(\.openURL, OpenURLAction { _ in
                        withAnimation(.easeOut(duration: 0.2)) { code = ""; app.signUpStage = .phone }
                        return .handled
                    })
            }
            ZStack {
                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        let chars = Array(code)
                        Text(i < chars.count ? String(chars[i]) : "")
                            .font(.system(size: 26, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(c.fg)
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.card))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(focus == .code && i == min(code.count, 5) ? c.pri : .clear, lineWidth: 2)
                            }
                    }
                }
                .accessibilityHidden(true)
                TextField("", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($focus, equals: .code)
                    .foregroundStyle(.clear)
                    .tint(.clear)
                    .accessibilityLabel("6-digit code")
                    .onChange(of: code) { _, v in
                        let d = String(v.filter(\.isNumber).prefix(6))
                        if d != v { code = d }
                        if d.count == 6 {
                            Task {
                                try? await Task.sleep(for: .milliseconds(350))
                                if code.count == 6 { verify() }
                            }
                        }
                    }
            }
            .contentShape(Rectangle())
            .onTapGesture { focus = .code }
            HStack {
                Button("Resend code") {
                    Task { try? await app.services.account.requestCode(phone: "+94" + digits) }
                    app.showToast("New code sent")
                }
                .textStyle(theme.type.label)
                .foregroundStyle(c.pri)
                .buttonStyle(.plain)
                Spacer()
                Text("Any 6 digits work until sign-in is connected")
                    .textStyle(theme.type.footnote).foregroundStyle(c.mut)
            }
        }
    }

    /// "Sent to +94 77 123 4567. Change", with Change as a link back.
    private var sentTo: AttributedString {
        var number = AttributedString(pretty)
        number.foregroundColor = theme.colors.fg
        var change = AttributedString("Change")
        change.link = URL(string: "lensdm-action:change-number")
        change.foregroundColor = theme.colors.pri
        return AttributedString("Sent to ") + number + AttributedString(". ") + change
    }

    private func sendCode() {
        guard phoneReady else { return }
        sending = true
        Task {
            try? await app.services.account.requestCode(phone: "+94" + digits)
            sending = false
            withAnimation(.easeOut(duration: 0.2)) { app.signUpStage = .code }
        }
    }

    private func verify() {
        guard code.count == 6 else { return }
        Task {
            let ok = (try? await app.services.account.verifyCode(code, phone: "+94" + digits)) ?? false
            if ok {
                focus = nil
                withAnimation(.easeOut(duration: 0.25)) {
                    app.signUpStage = nil
                    app.onboardingStep = 1
                }
            } else {
                Haptics.warning()
                code = ""
                app.showToast("That code didn't work. Try again.")
            }
        }
    }
}

// MARK: - 1 Language

private struct LanguageStep: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        FormPage {
            StepTitle(title: tr("Your language"))
            GroupedSection {
                ForEach(AppLanguage.allCases) { lang in
                    CheckRow(title: lang.native, subtitle: lang == .multilingual ? tr("Default") : nil, language: lang, isOn: app.language == lang) {
                        app.language = lang
                    }
                }
            }
        }
        .stepButtons {
            Button("Continue") { app.nextOnboardingStep() }.buttonStyle(.ld(.primary, size: .large))
        }
    }
}

// MARK: - 2 About you

private struct AboutYouStep: View {
    @State private var saving = false
    @State private var asksBirthday = false
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let ready = iAmA.wrappedValue != nil && !app.me.firstName.trimmingCharacters(in: .whitespaces).isEmpty
            && app.me.handleIsValid && CalendarDay.age(app.horoscope.dateOfBirth) >= 18
        FormPage {
            StepTitle(title: tr("About you"))
            GroupedSection(header: tr("Details"), footer: tr("You must be 18 or over.")) {
                iAmARow
                NameRows()
                FormDateRow(title: tr("Date of birth"), selection: $app.horoscope.dateOfBirth, range: ...CalendarDay.latestBirthday)
                SuggestionRow(title: tr("City"), list: Suggestion.towns, text: $app.me.city)
                CommunityRow()
            }
        }
        .stepButtons {
            Button(saving ? "Saving…" : "Continue") {
                guard app.isLive else { return app.nextOnboardingStep() }
                // Horoscopes depend on it, so nobody should keep the picker's date by mistake.
                if CalendarDay.text(app.horoscope.dateOfBirth) == CalendarDay.text(CalendarDay.firstBirthday) { asksBirthday = true } else { finish() }
            }
            .buttonStyle(.ld(.primary, size: .large, enabled: ready && !saving))
            .disabled(!ready || saving)
        }
        .alert(tr("Were you born on \(app.horoscope.dateOfBirth.text(date: .long))?"), isPresented: $asksBirthday) {
            Button("Change", role: .cancel) {}
            Button("Yes") { finish() }
        }
    }

    private func finish() {
        saving = true
        Task {
            await app.finishSignUp()
            saving = false
        }
    }

    /// Looks like a menu picker, which would tick Groom before there is a choice.
    private var iAmARow: some View {
        let gender = iAmA.wrappedValue
        return Menu {
            Toggle(isOn: Binding { gender == .male } set: { _ in iAmA.wrappedValue = .male }) {
                Label { Text("Groom") } icon: { Image(.groom) }
            }
            Toggle(isOn: Binding { gender == .female } set: { _ in iAmA.wrappedValue = .female }) {
                Label { Text("Bride") } icon: { Image(.bride) }
            }
        } label: {
            HStack(spacing: 4) {
                Text("I am a").foregroundStyle(theme.colors.fg)
                Spacer(minLength: 8)
                Group {
                    switch gender {
                    case .male:
                        Image(.groom).accessibilityHidden(true)
                        Text("Groom")
                    case .female:
                        Image(.bride).accessibilityHidden(true)
                        Text("Bride")
                    case nil: Text("Choose")
                    }
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small).accessibilityHidden(true)
                }
                .foregroundStyle(theme.colors.pri)
            }
            .textStyle(theme.type.body)
            .contentShape(Rectangle())
        }
    }

    /// Groom / Bride, or nothing yet: sets gender, and who the user is looking for.
    private var iAmA: Binding<MyProfile.Gender?> {
        Binding(
            get: { app.isLive && !app.choseGender ? nil : app.me.gender },
            set: { g in
                guard let g else { return }
                app.choseGender = true
                app.me.gender = g
                app.me.seeking = g == .male ? .bride : .groom
            }
        )
    }
}

/// First name, last name and username. Without a username, one is suggested
/// from the first name.
struct NameRows: View {
    @Environment(AppModel.self) private var app
    @FocusState private var focus: Field?
    @State private var username = "" // without .lens
    @State private var suggested = ""
    @State private var selection: TextSelection?

    private enum Field { case first, last, username }

    /// The first accounts have a username without the ending.
    private var hasEnding: Bool { app.me.handle.isEmpty || app.me.handle.hasSuffix(Username.ending) }

    var body: some View {
        @Bindable var app = app
        TextRow(title: tr("First name"), text: $app.me.firstName, prompt: tr("e.g. Amaya"), content: .givenName)
            .disabled(app.isLocked)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .focused($focus, equals: .first)
            .submitLabel(.next)
            .onSubmit { focus = .last }
            .task(id: app.me.firstName) { await suggest() }
        TextRow(title: tr("Last name"), text: $app.me.lastName, prompt: tr("e.g. Perera"), content: .familyName)
            .disabled(app.isLocked)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .focused($focus, equals: .last)
            .submitLabel(.next)
            .onSubmit { goToUsername() }
        TextRow(title: tr("Username"), text: $username, prompt: tr("e.g. amaya"), selection: $selection, ending: hasEnding ? Username.ending : nil) {
            Task {
                try? await Task.sleep(for: .milliseconds(50)) // the tap closes the keyboard of another field first
                focus = .username
                selection = TextSelection(insertionPoint: username.endIndex)
            }
        }
            .keyboardType(.asciiCapable) // also for those who write their name in Tamil or Sinhala
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: .username)
            .submitLabel(.done)
            .onChange(of: app.me.handle, initial: true) { _, new in
                if new != Username.full(username) { username = Username.typed(new) }
            }
            .onChange(of: username) { _, new in
                let clean = Username.cleaned(new)
                if clean != new { username = clean }
                if clean != Username.typed(app.me.handle) { app.me.handle = Username.full(clean) }
            }
    }

    private var canSuggest: Bool { username.isEmpty || app.me.handle == suggested }

    /// Follows the first name until the person writes a username.
    private func suggest() async {
        guard canSuggest, let start = Username.start(from: app.me.firstName) else { return }
        try? await Task.sleep(for: .milliseconds(400)) // still typing
        guard !Task.isCancelled, let free = try? await app.services.account.freeUsername(start),
              !Task.isCancelled, canSuggest, focus != .username else { return }
        (suggested, app.me.handle) = (free, free)
    }

    /// Selects a suggestion, so that typing replaces it.
    private func goToUsername() {
        focus = .username
        guard !username.isEmpty, app.me.handle == suggested else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(100)) // iOS puts the cursor at the end first
            if focus == .username, app.me.handle == suggested { selection = TextSelection(range: username.startIndex..<username.endIndex) }
        }
    }
}

/// A form row with a label on the left and an editable value on the right.
struct TextRow: View {
    let title: String
    @Binding var text: String
    var prompt = ""
    var content: UITextContentType? = nil
    var selection: Binding<TextSelection?>? = nil
    /// Fixed text after what is typed.
    var ending: String? = nil
    var onEndingTap: () -> Void = {}
    @Environment(\.theme) private var theme
    @Environment(\.inNativeForm) private var inForm

    var body: some View {
        HStack(spacing: 0) {
            Text(title).textStyle(theme.type.body).foregroundStyle(theme.colors.fg).lineLimit(1)
                .fixedSize()
                .padding(.trailing, 12)
                .accessibilityHidden(true)
            field
                .textStyle(theme.type.body)
                .multilineTextAlignment(.trailing)
                .textContentType(content)
                .foregroundStyle(theme.colors.mut)
                .accessibilityLabel(title) // the prompt would hide the title from VoiceOver
            if let ending {
                Text(verbatim: ending).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onEndingTap)
            }
        }
        .frame(minHeight: inForm ? nil : 44)
    }

    @ViewBuilder private var field: some View {
        if let selection {
            TextField(title, text: $text, selection: selection, prompt: Text(prompt))
        } else {
            TextField(title, text: $text, prompt: Text(prompt))
        }
    }
}

// MARK: - Photos (real accounts)

private struct PhotosStep: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let ready = !app.me.photos.isEmpty
        FormPage {
            StepTitle(title: tr("Add your photos"))
            PhotosSection()
        }
        .stepButtons {
            Button("Continue") { app.nextOnboardingStep() }
                .buttonStyle(.ld(.primary, size: .large, enabled: ready))
                .disabled(!ready)
            if !ready {
                Button("Add later") { app.nextOnboardingStep() }
                    .buttonStyle(.stepSecondary)
            }
        }
    }
}

// MARK: - Horoscope

private struct HoroscopeStep: View {
    @State private var saving = false
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let ready = !app.isLive || app.isNonBeliever || (app.horoscope.isComplete && app.hasPreference)
        FormPage {
            StepTitle(title: tr("Your horoscope"))
            GroupedSection(header: tr("Preference")) { SystemRows() }
            if !app.isNonBeliever {
                GroupedSection(header: tr("Birth details")) {
                    if app.isLive {
                        BirthRows()
                    } else {
                        FormDateRow(title: tr("Time of birth"), selection: $app.horoscope.timeOfBirth, mode: .time)
                        TextRow(title: tr("Place of birth"), text: $app.horoscope.placeOfBirth, prompt: tr("Town or city"))
                    }
                }
            }
            if !app.isLive { // the server has no place for written charts
                GroupedSection(separatorInset: 58) {
                    ChartUploadRow(fileName: $app.horoscope.uploadedChart)
                }
            }
        }
        .stepButtons {
            Button(saving ? "Working out your charts…" : "Continue") {
                guard app.isLive else {
                    Task { await app.refreshChart() }
                    return app.nextOnboardingStep()
                }
                if app.isNonBeliever { return app.nextOnboardingStep() }
                saving = true
                Task {
                    if await app.saveHoroscope() { app.nextOnboardingStep() }
                    saving = false
                }
            }
            .buttonStyle(.ld(.primary, size: .large, enabled: ready && !saving))
            .disabled(!ready || saving)
            if !app.isNonBeliever {
                Button("Add later") { app.nextOnboardingStep() }
                    .buttonStyle(.stepSecondary)
            }
        }
    }
}

/// The horoscope systems to compare people with, or none.
struct SystemRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ForEach(app.offeredSystems) { system in
            CheckRow(title: system.name, isOn: app.horoscope.systems.contains(system)) { app.toggle(system) }
        }
        if app.isLive {
            CheckRow(title: tr("Non-believer"), isOn: app.isNonBeliever) { app.toggleNonBeliever() }
        }
    }
}

/// "Upload your horoscope": a photo or PDF of a written chart.
struct ChartUploadRow: View {
    @Binding var fileName: String?
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Button {
            withAnimation(.easeOut(duration: 0.2)) { fileName = fileName == nil ? "horoscope.pdf" : nil }
        } label: {
            HStack(spacing: 12) {
                SettingsIcon(systemName: fileName == nil ? "arrow.up" : Icon.document.rawValue,
                             tone: fileName == nil ? .brand : .verified)
                VStack(alignment: .leading, spacing: 1) {
                    Text(fileName ?? "Upload your horoscope").textStyle(theme.type.body).foregroundStyle(c.fg)
                    Text(fileName == nil ? "A photo or PDF of your written chart (optional)" : "Uploaded · tap to remove")
                        .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - ID check (sample data; see LiveIDCheck)

/// Shared by onboarding and Me › Verification.
struct IDCheckStep: View {
    let inSheet: Bool
    let done: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        let v = app.verification
        FormPage {
            StepTitle(title: "Get verified", subtitle: "Families trust verified profiles. You get a blue badge and show up first in matches.")
            GroupedSection(header: "ID type") {
                Picker("ID type", selection: idType) {
                    ForEach(Verification.Document.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            GroupedSection(header: "Photos", footer: "Your ID is checked once and never shown on your profile or to matches.",
                           separatorInset: 58) {
                photoRow(on: $app.verification.hasFront,
                         label: v.document.needsBack ? "Front of \(v.document.rawValue)" : "Passport photo page",
                         symbol: Icon.idCard.rawValue)
                if v.document.needsBack {
                    photoRow(on: $app.verification.hasBack, label: "Back of \(v.document.rawValue)", symbol: Icon.flip.rawValue)
                }
                photoRow(on: $app.verification.hasSelfie, label: "Selfie", symbol: "face.smiling.inverse")
            }
        }
        .stepButtons {
            Button(v.isReady ? "Submit for review" : "Add your photos to continue") {
                guard v.isReady else { return }
                Task {
                    await app.submitVerification()
                    done()
                }
            }
            .buttonStyle(.ld(.primary, size: .large, enabled: v.isReady))
            .disabled(!v.isReady)
            Button(inSheet ? "Not now" : "Do this later") { done() }
                .buttonStyle(.stepSecondary)
        }
        .tint(c.pri)
    }

    /// Changing the ID type clears the photos taken of the old one.
    private var idType: Binding<Verification.Document> {
        Binding(
            get: { app.verification.document },
            set: { doc in
                app.verification.document = doc
                app.verification.hasFront = false
                app.verification.hasBack = false
            }
        )
    }

    private func photoRow(on: Binding<Bool>, label: String, symbol: String) -> some View {
        let c = theme.colors
        let isOn = on.wrappedValue
        return Button {
            if isOn { app.showToast("\(label) retaken") }
            on.wrappedValue = true
        } label: {
            HStack(spacing: 12) {
                SettingsIcon(systemName: symbol, tone: isOn ? .verified : .brand)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).textStyle(theme.type.body).foregroundStyle(c.fg)
                    Text(isOn ? "Added · tap to retake" : "Tap to take a photo")
                        .textStyle(theme.type.footnote).foregroundStyle(isOn ? c.ok : c.mut)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "camera.fill")
                    .font(.system(size: isOn ? 22 : 19))
                    .foregroundStyle(isOn ? c.ok : c.pri)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 5 Interests

private struct InterestsStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let ready = app.interests.count >= 3
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                StepTitle(title: "What do you enjoy?",
                          subtitle: "Pick at least three. We use these for your feed and to find people like you.")
                FlowLayout(spacing: 8) {
                    ForEach(MockData.interests, id: \.self) { interest in
                        let on = app.interests.contains(interest)
                        Chip(label: interest, isOn: on, showsCheck: true) {
                            if on { app.interests.remove(interest) } else { app.interests.insert(interest) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .stepButtons {
            Button(ready ? "Start exploring" : "Pick \(3 - app.interests.count) more") {
                if ready { app.finishOnboarding() }
            }
            .buttonStyle(.ld(.primary, size: .large, enabled: ready))
            .animation(.easeOut(duration: 0.2), value: ready)
        }
    }
}
