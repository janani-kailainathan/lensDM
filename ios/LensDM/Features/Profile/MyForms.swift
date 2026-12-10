import SwiftUI

/// Me › Profile: verification status and biodata.
struct MyDetailsForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var showVerify = false
    @Environment(ThemeStore.self) private var themeStore

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 16) {
            verificationCard
            LabeledField(label: "Full name", text: $app.me.name)
            FieldLabel(label: "I am") {
                ChoiceCards(options: [
                    .init(value: MyProfile.Gender.male, label: "Male", mark: .glyph("\u{2642}\u{FE0E}")),
                    .init(value: MyProfile.Gender.female, label: "Female", mark: .glyph("\u{2640}\u{FE0E}")),
                ], selection: $app.me.gender, accessibilityLabel: "I am")
            }
            HStack(alignment: .top, spacing: 10) {
                FieldLabel(label: "Date of birth") {
                    FieldBox {
                        DatePicker("", selection: $app.horoscope.dateOfBirth, displayedComponents: .date).labelsHidden()
                    }
                }
                LabeledField(label: "Height", text: $app.me.height)
            }
            FieldLabel(label: "Religion and community") {
                MenuField(selection: $app.me.community, options: MyProfile.communities,
                          accessibilityLabel: "Religion and community")
            }
            FieldLabel(label: "Mother tongue") {
                ChoiceCards(options: MyProfile.Tongue.allCases.map { .init(value: $0, label: $0.rawValue) },
                            selection: $app.me.tongue, arrangement: .centered, accessibilityLabel: "Mother tongue")
            }
            LabeledField(label: "Education", text: $app.me.education)
            HStack(alignment: .top, spacing: 10) {
                LabeledField(label: "Profession", text: $app.me.job)
                LabeledField(label: "Lives in", text: $app.me.city)
            }
            LabeledField(label: "About me", text: $app.me.bio, axis: .vertical, minLines: 3)
            FieldLabel(label: "Looking for") {
                ChoiceCards(options: PartnerRole.allCases.map { .init(value: $0, label: $0.rawValue, mark: .symbol(.favorite)) },
                            selection: $app.me.seeking, accessibilityLabel: "Looking for")
            }
            Button("Save profile") {
                Task {
                    try? await app.services.account.save(app.me)
                    app.showToast("Profile saved")
                }
            }
            .buttonStyle(.ld(.primary, size: .large, shape: .card))
        }
        .onChange(of: app.me.seeking) { Task { await app.refreshChart() } }
        .sheet(isPresented: $showVerify) {
            NavigationStack {
                IDCheckStep(inSheet: true) { showVerify = false }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .background(themeStore.theme(.light).colors.bg.ignoresSafeArea())
            }
            .themed(themeStore.theme(.light))
            .toastHost()
        }
    }

    private var verificationCard: some View {
        let c = theme.colors
        let status = app.verification.status
        let (icon, color, bg, border, title, sub): (Icon, Color, Color, Color, String, String) = switch status {
        case .verified: (.verified, c.ok, c.okbg, c.ok, "Verified member", "Your ID has been checked.")
        case .pending: (.hourglass, c.gold, c.card, c.bd, "Verification in review", "We will let you know within 24 hours.")
        case .none: (.shieldWarning, c.gold, c.card, c.gold, "Not verified yet", "Verify your ID to get a badge and appear first in matches.")
        }
        return HStack(spacing: 12) {
            Image(icon).font(.system(size: 24)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).textStyle(theme.type.bodyStrong).foregroundStyle(c.fg)
                Text(sub).textStyle(theme.type.body).foregroundStyle(c.mut)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if status == .none {
                Button("Verify now") { showVerify = true }
                    .buttonStyle(.ld(.primary, size: .compact, shape: .capsule, fullWidth: false))
                    .fixedSize()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(border, lineWidth: 1))
    }
}

/// Me › Horoscope: birth details first, then the systems to read the chart
/// with, then a section per chosen system.
struct MyHoroscopeForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 24) {
            birthDetails
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Preferred horoscope").textStyle(theme.type.label).foregroundStyle(theme.colors.mut)
                    Spacer(minLength: 8)
                    Text("Select one or more").textStyle(theme.type.caption).foregroundStyle(theme.colors.mut)
                }
                HoroscopeSystemPicker(selection: $app.horoscope.systems)
            }
            ForEach(HoroscopeSystem.allCases.filter(app.horoscope.systems.contains)) { system in
                HoroscopeSection(system: system, chart: app.myChart, horoscope: app.horoscope)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            ChartUploadButton(fileName: $app.horoscope.uploadedChart)
            FieldLabel(label: "Who can see my chart") {
                ChoiceCards(options: Horoscope.Visibility.allCases.map { .init(value: $0, label: $0.rawValue) },
                            selection: $app.horoscope.visibility, arrangement: .centered,
                            accessibilityLabel: "Who can see my chart")
            }
            Button("Save horoscope") {
                Task {
                    try? await app.services.account.save(app.horoscope)
                    await app.refreshChart()
                    app.showToast("Horoscope saved. Match scores updated.")
                }
            }
            .buttonStyle(.ld(.primary, size: .large, shape: .card))
        }
        .animation(.smooth(duration: 0.24), value: app.horoscope.systems)
        .onChange(of: app.horoscope.dateOfBirth) { Task { await app.refreshChart() } }
        .onChange(of: app.horoscope.nameAtBirth) { Task { await app.refreshChart() } }
    }

    private var birthDetails: some View {
        @Bindable var app = app
        let c = theme.colors
        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { birthHeading; Spacer(minLength: 4); autoBadge }
                VStack(alignment: .leading, spacing: 8) { birthHeading; autoBadge }
            }
            PairRow {
                FieldLabel(label: "Date of birth") {
                    FieldBox { DatePicker("", selection: $app.horoscope.dateOfBirth, displayedComponents: .date).labelsHidden() }
                }
                FieldLabel(label: "Time of birth") {
                    FieldBox { DatePicker("", selection: $app.horoscope.timeOfBirth, displayedComponents: .hourAndMinute).labelsHidden() }
                }
            }
            PairRow {
                LabeledField(label: "Place of birth", text: $app.horoscope.placeOfBirth, placeholder: "Town or city")
                LabeledField(label: "Name at birth", text: $app.horoscope.nameAtBirth)
            }
        }
        .padding(16)
        .cardBackground()
        .environment(\.fieldFill, c.bg)
    }

    private var birthHeading: some View {
        HStack(spacing: 8) {
            Image(.clock).font(.system(size: 18)).foregroundStyle(theme.colors.gold)
            Text("Birth details").textStyle(theme.type.labelStrong).foregroundStyle(theme.colors.fg)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var autoBadge: some View {
        Text("Auto-calculates charts")
            .textStyle(theme.type.caption)
            .foregroundStyle(theme.colors.onGoldContainer)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(theme.colors.goldContainer))
    }
}

/// Porondam, Thirukanitham, Astrology, Numerology as two-by-two pill cards.
/// Shared by Me › Horoscope and onboarding.
struct HoroscopeSystemPicker: View {
    @Binding var selection: Set<HoroscopeSystem>

    var body: some View {
        MultiChoiceCards(options: HoroscopeSystem.allCases.map { .init(value: $0, label: $0.name, detail: $0.detail) },
                         selection: $selection, accessibilityLabel: "Preferred horoscope")
    }
}

/// Two fields side by side, stacked at accessibility text sizes.
struct PairRow<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let layout = dynamicType.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout { content }
    }
}

/// "Upload your horoscope" target. Picking a real file comes with the
/// network layer; for now it toggles a sample file name.
struct ChartUploadButton: View {
    @Binding var fileName: String?
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let has = fileName != nil
        let shape = RoundedRectangle(cornerRadius: theme.metrics.radiusL, style: .continuous)
        Button { fileName = has ? nil : "horoscope_sahan.pdf" } label: {
            HStack(spacing: 12) {
                Image(has ? .document : .upload)
                    .font(.system(size: 20))
                    .foregroundStyle(has ? c.pfg : c.pri)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous)
                        .fill(has ? c.pri : c.priContainer))
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileName ?? "Upload your horoscope").textStyle(theme.type.bodyStrong).foregroundStyle(c.fg)
                    Text(has ? "Uploaded · tap to remove" : "A photo or PDF of your written chart (optional)")
                        .textStyle(theme.type.label).foregroundStyle(c.mut)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(shape.fill(c.card))
            .overlay(shape.strokeBorder(has ? c.pri : c.bdStrong, style: StrokeStyle(lineWidth: 1, dash: has ? [] : [5, 4])))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}
