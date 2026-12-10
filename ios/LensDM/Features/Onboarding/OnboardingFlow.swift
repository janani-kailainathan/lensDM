import SwiftUI

/// Sign in, then five steps: language, about you, horoscope, ID check and
/// interests. Always dark, like the welcome video wall it starts on.
struct OnboardingFlow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    static let stepCount = 5

    var body: some View {
        let step = app.onboardingStep
        ZStack {
            theme.colors.bg.ignoresSafeArea()
            if step == 0 {
                WelcomeStep()
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    progressHeader(step)
                    Group {
                        switch step {
                        case 1: LanguageStep()
                        case 2: AboutYouStep()
                        case 3: HoroscopeStep()
                        case 4: IDCheckStep(inSheet: false) { app.nextOnboardingStep() }
                        default: InterestsStep()
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                    .id(step)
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

    private func progressHeader(_ step: Int) -> some View {
        let c = theme.colors
        return HStack(spacing: 10) {
            BackChevron { withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = max(0, step - 1) } }
            HStack(spacing: 5) {
                ForEach(1...Self.stepCount, id: \.self) { n in
                    Capsule().fill(step >= n ? c.pri : c.mut.opacity(0.32)).frame(height: 4)
                }
            }
            .animation(.easeOut(duration: 0.3), value: step)
            .accessibilityElement()
            .accessibilityLabel("Step \(step) of \(Self.stepCount)")
            Text("\(step) of \(Self.stepCount)")
                .textStyle(theme.type.label)
                .monospacedDigit()
                .foregroundStyle(c.mut)
                .frame(width: 44, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .frame(height: 44)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

extension AppModel {
    func nextOnboardingStep() {
        withAnimation(.smooth(duration: 0.3)) { onboardingStep += 1 }
    }
}

/// The blue back chevron at the top left of onboarding screens.
private struct BackChevron: View {
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(.back)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(theme.colors.pri)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -12)
        .accessibilityLabel("Back")
    }
}

/// Large title and subtitle at the top of a step.
private struct StepTitle: View {
    let title: String
    let subtitle: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .textStyle(theme.type.h1)
                .foregroundStyle(theme.colors.fg)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .textStyle(theme.type.body)
                .foregroundStyle(theme.colors.mut)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// A form styled for the app: grouped rows on the card colour over the
    /// screen background.
    func ldForm() -> some View {
        modifier(LDFormStyle())
    }

    /// Puts a view in a form without a card behind it.
    func bareFormRow() -> some View {
        listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
    }

    /// A step title as a section header: no uppercase, aligned with the cards.
    func formTitle() -> some View {
        textCase(nil)
            .listRowInsets(EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0))
    }

    /// Buttons pinned under a step.
    func stepButtons<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) { buttons() }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 8)
        }
    }
}

private struct LDFormStyle: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(theme.colors.bg)
            .listRowBackground(theme.colors.card)
            .listSectionSpacing(24)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.defaultMinListRowHeight, 44)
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

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .textStyle(theme.type.body)
                        .environment(\.scriptLanguage, language ?? .english)
                        .foregroundStyle(theme.colors.fg)
                    if let subtitle {
                        Text(subtitle).textStyle(theme.type.footnote).foregroundStyle(theme.colors.mut)
                    }
                }
                Spacer()
                if isOn {
                    Image(.check)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.colors.pri)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            VideoWall()
                .frame(height: 560)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            LinearGradient(stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .black.opacity(0), location: 0.18),
                .init(color: .black.opacity(0), location: 0.34),
                .init(color: .black.opacity(0.92), location: 0.58),
                .init(color: .black, location: 0.68),
            ], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            HStack(spacing: 6) {
                VennGlyph(lineWidth: 1.8)
                    .foregroundStyle(.white)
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
                    matchPill
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Meet your match, then meet the family.")
                            .textStyle(theme.type.display)
                            .foregroundStyle(m.fg)
                        Text("Short videos from real, verified people. Porondam, thirukanitham and numerology checked for you.")
                            .textStyle(theme.type.body)
                            .foregroundStyle(Color(hex: 0xEBEBF5, opacity: 0.7))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    buttons.padding(.top, 6)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
                .containerRelativeFrame(.vertical, alignment: .bottom) { h, _ in h }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private var matchPill: some View {
        HStack(spacing: 10) {
            HStack(spacing: -8) {
                Avatar(initial: "S", tint: Color(hex: 0x45202C), size: 30).overlay(Circle().stroke(.black, lineWidth: 2))
                Avatar(initial: "N", tint: Color(hex: 0x2A3F3A), size: 30).overlay(Circle().stroke(.black, lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("92% match").font(.system(size: 15, weight: .semibold))
                Text("Porondam 19/20 · Life path 7 & 9").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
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

            Button { app.nextOnboardingStep() } label: {
                Label("Sign in with Apple", systemImage: Icon.apple.rawValue)
                    .foregroundStyle(.black)
                    .textStyle(theme.type.bodyStrong)
                    .frame(maxWidth: .infinity, minHeight: theme.metrics.buttonLarge)
                    .background(Capsule().fill(.white))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                ForEach(["Google", "Facebook", "Instagram"], id: \.self) { name in
                    Button(name) { app.nextOnboardingStep() }
                        .textStyle(theme.type.label)
                        .fontWeight(.medium)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(Capsule())
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .accessibilityLabel("Continue with \(name)")
                }
            }

            Button { app.skipOnboarding() } label: {
                HStack(spacing: 2) {
                    Text("Look around first")
                    Image(.chevronRight).font(.system(size: 14, weight: .semibold))
                }
                .textStyle(theme.type.labelStrong)
                .foregroundStyle(.white)
                .frame(minHeight: 44)
                .padding(.horizontal, 10)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)

            Text("By continuing you agree to the [Terms](https://lensdm.com/terms) and [Privacy Policy](https://lensdm.com/privacy).")
                .textStyle(theme.type.caption)
                .fontWeight(.regular)
                .foregroundStyle(Color(hex: 0xEBEBF5, opacity: 0.55))
                .tint(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, -8)
        }
    }
}

/// Three columns of people's videos drifting slowly behind the welcome text.
private struct VideoWall: View {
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
                RadialGradient(colors: [.white.opacity(0.22), .clear], center: UnitPoint(x: 0.25, y: 0.15),
                               startRadius: 0, endRadius: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 5) {
                    Circle().fill(a).frame(width: 18, height: 18).overlay(Circle().stroke(.white.opacity(0.6), lineWidth: 1.5))
                    Text("@\(tile.creator.handle)").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                if let p = tile.percent {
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
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        if stage == .code { code = ""; app.signUpStage = .phone } else { app.signUpStage = nil }
                    }
                } label: {
                    Image(.back).font(.system(size: 24, weight: .medium)).foregroundStyle(c.pri)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -12)
                .accessibilityLabel("Back")
                Spacer()
            }
            .frame(height: 44)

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
        .onAppear { focus = stage == .phone ? .phone : .code }
        .onChange(of: stage) { _, s in focus = s == .phone ? .phone : .code }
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
        Form {
            Section {} header: { StepTitle(title: "Choose your language", subtitle: "Menus, captions and suggestions will use this.").formTitle() }
            Section {
                ForEach(AppLanguage.allCases) { lang in
                    CheckRow(title: lang.native, subtitle: lang.english, language: lang, isOn: app.language == lang) {
                        app.language = lang
                    }
                }
            }
        }
        .ldForm()
        .stepButtons {
            Button("Continue") { app.nextOnboardingStep() }.buttonStyle(.ld(.primary, size: .large))
        }
    }
}

// MARK: - 2 About you

private struct AboutYouStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let ready = !app.me.name.trimmingCharacters(in: .whitespaces).isEmpty
        Form {
            Section {} header: { StepTitle(title: "About you", subtitle: "This is what matches see first. You can edit it anytime.").formTitle() }
            Section {
                Picker("I am a", selection: iAmA) {
                    Text("Groom").tag(MyProfile.Gender.male)
                    Text("Bride").tag(MyProfile.Gender.female)
                }
                .pickerStyle(.segmented)
                .bareFormRow()
            } header: {
                Text("I am a")
            } footer: {
                Text("You'll see \(app.me.gender == .male ? "brides" : "grooms") with match scores.")
            }
            Section("Details") {
                TextRow(title: "Name", text: $app.me.name, prompt: "Your full name", content: .name)
                DatePicker("Date of birth", selection: $app.horoscope.dateOfBirth, in: ...Date.now, displayedComponents: .date)
                TextRow(title: "City", text: $app.me.city, prompt: "Where you live", content: .addressCity)
                TextRow(title: "Community", text: $app.me.community, prompt: "e.g. Sinhala Buddhist")
            }
        }
        .ldForm()
        .stepButtons {
            Button("Continue") { if ready { app.nextOnboardingStep() } }
                .buttonStyle(.ld(.primary, size: .large, enabled: ready))
                .disabled(!ready)
        }
    }

    /// Groom / Bride: sets gender, and who the user is looking for.
    private var iAmA: Binding<MyProfile.Gender> {
        Binding(
            get: { app.me.gender },
            set: { g in
                app.me.gender = g
                app.me.seeking = g == .male ? .bride : .groom
            }
        )
    }
}

/// A form row with a label on the left and an editable value on the right.
struct TextRow: View {
    let title: String
    @Binding var text: String
    var prompt = ""
    var content: UITextContentType? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text, prompt: Text(prompt))
                .multilineTextAlignment(.trailing)
                .textContentType(content)
                .foregroundStyle(theme.colors.mut)
        }
    }
}

// MARK: - 3 Horoscope

private struct HoroscopeStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        Form {
            Section {} header: { StepTitle(title: "Your horoscope", subtitle: "Optional. Add it and your matches show compatibility in the systems you pick. Only people you accept can see your chart.").formTitle() }
            Section("Match using") {
                ForEach(HoroscopeSystem.allCases) { system in
                    let on = app.horoscope.systems.contains(system)
                    CheckRow(title: system.name, subtitle: system.detail, isOn: on) {
                        if on {
                            if app.horoscope.systems.count > 1 { app.horoscope.systems.remove(system) }
                        } else {
                            app.horoscope.systems.insert(system)
                        }
                    }
                }
            }
            Section {
                DatePicker("Time of birth", selection: $app.horoscope.timeOfBirth, displayedComponents: .hourAndMinute)
                TextRow(title: "Place of birth", text: $app.horoscope.placeOfBirth, prompt: "Town or city")
            } header: {
                Text("Birth details")
            } footer: {
                Text("We work out your star, rasi and life path from these.")
            }
            Section {
                ChartUploadRow(fileName: $app.horoscope.uploadedChart)
            }
        }
        .ldForm()
        .stepButtons {
            Button("Continue") {
                Task { await app.refreshChart() }
                app.nextOnboardingStep()
            }
            .buttonStyle(.ld(.primary, size: .large))
            Button("Add later") { app.nextOnboardingStep() }
                .buttonStyle(.ld(.link, size: .compact))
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
                             tint: fileName == nil ? c.pri : c.ok)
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

// MARK: - 4 ID check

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
        Form {
            Section {} header: { StepTitle(title: "Get verified", subtitle: "Families trust verified profiles. You get a blue badge and show up first in matches.").formTitle() }
            Section("ID type") {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Verification.Document.allCases, id: \.self) { doc in
                            Chip(label: doc.rawValue, isOn: v.document == doc, height: 32) {
                                app.verification.document = doc
                                app.verification.hasFront = false
                                app.verification.hasBack = false
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .bareFormRow()
            }
            Section {
                photoRow(on: $app.verification.hasFront,
                         label: v.document.needsBack ? "Front of \(v.document.rawValue)" : "Passport photo page",
                         symbol: Icon.idCard.rawValue)
                if v.document.needsBack {
                    photoRow(on: $app.verification.hasBack, label: "Back of \(v.document.rawValue)", symbol: Icon.flip.rawValue)
                }
                photoRow(on: $app.verification.hasSelfie, label: "Selfie", symbol: "face.smiling.inverse")
            } header: {
                Text("Photos")
            } footer: {
                Text("Your ID is checked once and never shown on your profile or to matches.")
            }
        }
        .ldForm()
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
                .buttonStyle(.ld(.link, size: .compact))
        }
        .tint(c.pri)
    }

    private func photoRow(on: Binding<Bool>, label: String, symbol: String) -> some View {
        let c = theme.colors
        let isOn = on.wrappedValue
        return Button {
            if isOn { app.showToast("\(label) retaken") }
            on.wrappedValue = true
        } label: {
            HStack(spacing: 12) {
                SettingsIcon(systemName: symbol, tint: isOn ? c.ok : c.pri)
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
            .padding(.vertical, 6)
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
            .padding(.horizontal, 16)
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
