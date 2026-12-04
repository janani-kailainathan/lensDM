import SwiftUI

/// Sign-in, interests, horoscope, ID check and language. Always light.
struct OnboardingFlow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let step = app.onboardingStep
        VStack(spacing: 0) {
            if step > 0 { progressHeader(step) }
            Group {
                switch step {
                case 0: WelcomeStep()
                case 1: InterestsStep()
                case 2: HoroscopeStep()
                case 3: IDCheckStep(inSheet: false) { next() }
                default: LanguageStep()
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            .id(step)
        }
        .padding(.horizontal, 24)
        .padding(.top, step == 0 ? 10 : 6)
        .padding(.bottom, 8)
        .background(theme.colors.bg.ignoresSafeArea())
    }

    private func next() {
        withAnimation(.smooth(duration: 0.3)) { app.onboardingStep += 1 }
    }

    private func progressHeader(_ step: Int) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            IconButton(icon: .back, label: "Back", iconSize: 20) {
                withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = max(0, step - 1) }
            }
            .padding(.leading, -10)
            HStack(spacing: 6) {
                ForEach(1...4, id: \.self) { n in
                    Capsule().fill(step >= n ? c.pri : c.bd).frame(height: 4)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(step) of 4")
            if step == 2 || step == 3 {
                Button("Skip") { next() }
                    .textStyle(theme.type.bodyStrong)
                    .foregroundStyle(c.pri)
                    .frame(minWidth: 34, minHeight: 44)
            } else {
                Color.clear.frame(width: 34, height: 44)
            }
        }
        .frame(height: 44)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - Welcome

private struct WelcomeStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        GeometryReader { geo in
        ScrollView {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                ZStack(alignment: .top) {
                    introCard(c.pop, c.bd, rotation: -8).offset(x: -95, y: 26)
                    introCard(c.pop, c.bd, rotation: 8).offset(x: 95, y: 32)
                    Stripes(a: c.pri, b: c.pri.opacity(0.85), width: 12)
                        .frame(width: 132, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.gold, lineWidth: 3))
                        .overlay { PlaceholderLabel(text: "your intro", color: .white) }
                        .shadow(color: c.pri.opacity(0.45), radius: 20, y: 20)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 226)
                .dynamicTypeSize(...DynamicTypeSize.large)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Meet your match, then meet the family.")
                        .textStyle(theme.type.display)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(c.fg)
                    Text("Get to know people through short videos. Porondam, porutham and numerology are checked for you.")
                        .textStyle(theme.type.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(c.mut)
                }
            }

            Spacer(minLength: 20)

            VStack(spacing: 12) {
                Button { next() } label: {
                    HStack(spacing: 10) {
                        Image(.smartphone).font(.system(size: 17))
                        Text("Continue with phone number")
                    }
                }
                .buttonStyle(.ld(.primary, size: .hero, shape: .capsule))
                .shadow(color: c.pri.opacity(0.5), radius: 12, y: 10)

                HStack(spacing: 12) {
                    Rectangle().fill(c.bd).frame(height: 1)
                    Text("or continue with").textStyle(theme.type.label).foregroundStyle(c.mut).fixedSize()
                    Rectangle().fill(c.bd).frame(height: 1)
                }

                Button { next() } label: {
                    HStack(spacing: 8) {
                        Image(.apple).font(.system(size: 18))
                        Text("Sign in with Apple")
                    }
                    .foregroundStyle(c.card)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(c.fg))
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    ForEach(["Google", "Facebook", "Instagram"], id: \.self) { name in
                        Button(name) { next() }
                            .buttonStyle(.ld(.secondary, size: .regular, shape: .capsule))
                            .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
                    }
                }

                HStack(spacing: 4) {
                    Button { next() } label: {
                        HStack(spacing: 6) {
                            Image(.mail).font(.system(size: 15)).foregroundStyle(c.mut)
                            Text("Use email").foregroundStyle(c.fg)
                        }
                        .textStyle(theme.type.bodyMedium)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    Circle().fill(c.mut.opacity(0.6)).frame(width: 3, height: 3)
                    Button { app.skipOnboarding() } label: {
                        HStack(spacing: 4) {
                            Text("Look around first")
                            Image(.arrowForward).font(.system(size: 14))
                        }
                        .textStyle(theme.type.bodyMedium)
                        .foregroundStyle(c.pri)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }

                Text("By continuing you agree to the [Terms](https://lensdm.com/terms) and [Privacy Policy](https://lensdm.com/privacy).")
                    .textStyle(theme.type.label)
                    .foregroundStyle(c.mut)
                    .tint(c.fg)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(minHeight: geo.size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        }
    }

    private func introCard(_ a: Color, _ b: Color, rotation: Double) -> some View {
        Stripes(a: a, b: b, width: 12)
            .frame(width: 110, height: 176)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { Text("intro").textStyle(theme.type.mono).foregroundStyle(theme.colors.mut) }
            .rotationEffect(.degrees(rotation))
    }

    private func next() {
        withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = 1 }
    }
}

// MARK: - Interests

private struct InterestsStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let ready = app.interests.count >= 3
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What do you like watching?").textStyle(theme.type.h1).foregroundStyle(c.fg)
                    Text("Pick at least three. You can change these later.").textStyle(theme.type.body).foregroundStyle(c.mut)
                    FlowLayout(spacing: 10) {
                        ForEach(MockData.interests, id: \.self) { interest in
                            let on = app.interests.contains(interest)
                            Chip(label: interest, isOn: on, showsCheck: true) {
                                if on { app.interests.remove(interest) } else { app.interests.insert(interest) }
                            }
                        }
                    }
                    .padding(.top, 16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            Button(ready ? "Continue" : "Pick \(3 - app.interests.count) more") {
                guard ready else { return }
                withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = 2 }
            }
            .buttonStyle(.ld(.primary, size: .large, enabled: ready))
            .animation(.easeOut(duration: 0.2), value: ready)
        }
        .padding(.top, 24)
    }
}

// MARK: - Horoscope

private struct HoroscopeStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        VStack(spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Text("Your horoscope").textStyle(theme.type.h1).foregroundStyle(c.fg)
                        Text("Optional").textStyle(theme.type.badge).foregroundStyle(c.mut)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(c.pop))
                    }
                    Text("Add it now or later from Me › Horoscope. With it, every match shows porondam, porutham and numerology. Your chart is only shown to people you accept.")
                        .textStyle(theme.type.body).foregroundStyle(c.mut)
                    SegmentedChoice(options: MatchingStyle.allCases.map { ($0, $0.label) }, selection: $app.horoscope.style,
                                    look: .raised, accessibilityLabel: "Matching style")
                    LabeledField(label: "Full name at birth", text: $app.horoscope.nameAtBirth, strong: true)
                    HStack(alignment: .top, spacing: 10) {
                        FieldLabel(label: "Date of birth", strong: true) {
                            FieldBox { DatePicker("", selection: $app.horoscope.dateOfBirth, displayedComponents: .date).labelsHidden() }
                        }
                        FieldLabel(label: "Time of birth", strong: true) {
                            FieldBox { DatePicker("", selection: $app.horoscope.timeOfBirth, displayedComponents: .hourAndMinute).labelsHidden() }
                        }
                    }
                    LabeledField(label: "Place of birth", text: $app.horoscope.placeOfBirth, placeholder: "Town or city",
                                 strong: true)
                    HStack(spacing: 8) {
                        Image(.sparkles).font(.system(size: 17)).foregroundStyle(c.gold)
                        Text("Life path number \(Text("\(Numerology.lifePath(app.horoscope.dateOfBirth))").font(theme.type.bodyStrong.font(dynamicType)).monospacedDigit()) \(Text("· from your date of birth").foregroundStyle(c.mut))")
                            .textStyle(theme.type.body)
                            .foregroundStyle(c.fg)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
                    ChartUploadButton(fileName: $app.horoscope.uploadedChart, dashed: c.bdStrong, filled: c.pri)
                }
                .padding(.top, 24).padding(.bottom, 16).padding(.horizontal, 2)
            }
            .scrollDismissesKeyboard(.interactively)

            Button(app.horoscope.isComplete ? "Save and continue" : "Continue") {
                Task { await app.refreshChart() }
                withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = 3 }
            }
            .buttonStyle(.ld(.primary, size: .large))
            Button("Skip for now") { withAnimation(.smooth(duration: 0.3)) { app.onboardingStep = 3 } }
                .buttonStyle(.ld(.quiet, size: .compact))
        }
    }
}

// MARK: - ID check

/// Shared by onboarding and Me › Profile › Verify now.
struct IDCheckStep: View {
    let inSheet: Bool
    let done: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        let v = app.verification
        VStack(spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Verify your identity").textStyle(theme.type.h1).foregroundStyle(c.fg)
                    Text("LensDM is a verified community, so families can trust who they're talking to. Your ID is checked once and never shown on your profile.")
                        .textStyle(theme.type.body).foregroundStyle(c.mut)
                    SegmentedChoice(options: Verification.Document.allCases.map { ($0, $0.rawValue) },
                                    selection: $app.verification.document, look: .raised, accessibilityLabel: "ID type")
                    HStack(spacing: 10) {
                        if v.document.needsBack {
                            tile(on: $app.verification.hasFront, label: "Front", icon: .idCard, height: 128)
                            tile(on: $app.verification.hasBack, label: "Back", icon: .flip, height: 128)
                        } else {
                            tile(on: $app.verification.hasFront, label: "Photo page", icon: .idCard, height: 128)
                        }
                    }
                    tile(on: $app.verification.hasSelfie, label: "Take a selfie", icon: .face, height: 112,
                         sub: "So we can match your face to your ID")
                    HStack(alignment: .top, spacing: 10) {
                        Image(.verified).font(.system(size: 18)).foregroundStyle(c.ok)
                        Text("Verified members get a green badge, show up first in matches, and can message anyone.")
                            .textStyle(theme.type.body).foregroundStyle(c.fg)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.okbg))
                }
                .padding(.top, 24).padding(.bottom, 16).padding(.horizontal, 2)
            }
            Button(v.isReady ? "Submit for verification" : "Add your ID and a selfie") {
                guard v.isReady else { return }
                Task {
                    await app.submitVerification()
                    done()
                }
            }
            .buttonStyle(.ld(.primary, size: .large, enabled: v.isReady))
            Button(inSheet ? "Not now" : "Skip for now · verify later") { done() }
                .buttonStyle(.ld(.quiet, size: .compact))
        }
    }

    private func tile(on: Binding<Bool>, label: String, icon: Icon, height: CGFloat, sub: String = "Tap to take a photo") -> some View {
        let c = theme.colors
        let isOn = on.wrappedValue
        return Button { on.wrappedValue.toggle() } label: {
            VStack(spacing: 8) {
                Image(isOn ? .check : icon)
                    .font(.system(size: 18, weight: isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? c.pfg : c.pri)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isOn ? c.pri : c.pop))
                Text(label).textStyle(theme.type.label).foregroundStyle(c.fg)
                Text(isOn ? "Added · tap to retake" : sub).textStyle(theme.type.label).foregroundStyle(c.mut)
                    .multilineTextAlignment(.center)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOn ? c.card : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isOn ? c.pri : c.bdStrong, style: StrokeStyle(lineWidth: 1.5, dash: isOn ? [] : [5, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Language

private struct LanguageStep: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 10) {
          ScrollView {
           VStack(alignment: .leading, spacing: 10) {
            Text("Choose your language").textStyle(theme.type.h1).foregroundStyle(c.fg)
            Text("Captions, menus and suggestions will follow this.").textStyle(theme.type.body).foregroundStyle(c.mut)
            VStack(spacing: 10) {
                ForEach(AppLanguage.allCases) { lang in
                    let on = app.language == lang
                    Button { app.language = lang } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(lang.native)
                                    .textStyle(theme.type.h3)
                                    .environment(\.scriptLanguage, lang)
                                    .foregroundStyle(c.fg)
                                Text(lang.english).textStyle(theme.type.label).foregroundStyle(c.mut)
                            }
                            Spacer()
                            Circle().strokeBorder(on ? c.pri : c.bd, lineWidth: 2).frame(width: 22, height: 22)
                                .overlay { if on { Circle().fill(c.pri).frame(width: 10, height: 10) } }
                        }
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? c.pri : c.bd, lineWidth: 2))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }
            .padding(.top, 16)
           }
           .frame(maxWidth: .infinity, alignment: .leading)
          }
          .scrollBounceBehavior(.basedOnSize)
            Button("Find my matches") { app.finishOnboarding() }
                .buttonStyle(.ld(.primary, size: .large))
        }
        .padding(.top, 24)
    }
}
