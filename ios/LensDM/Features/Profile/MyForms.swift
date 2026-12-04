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

/// Me › Horoscope: chart facts and birth details.
struct MyHoroscopeForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                fact("Nakath", app.myChart.star)
                fact("Rashi", app.myChart.rasi)
                fact("Life path", "\(Numerology.lifePath(app.horoscope.dateOfBirth))")
            }
            FieldLabel(label: "Matching style") {
                SegmentedChoice(options: MatchingStyle.allCases.map { ($0, $0.label) }, selection: $app.horoscope.style,
                                accessibilityLabel: "Matching style")
            }
            LabeledField(label: "Full name at birth", text: $app.horoscope.nameAtBirth)
            HStack(alignment: .top, spacing: 10) {
                FieldLabel(label: "Date of birth") {
                    FieldBox { DatePicker("", selection: $app.horoscope.dateOfBirth, displayedComponents: .date).labelsHidden() }
                }
                FieldLabel(label: "Time of birth") {
                    FieldBox { DatePicker("", selection: $app.horoscope.timeOfBirth, displayedComponents: .hourAndMinute).labelsHidden() }
                }
            }
            LabeledField(label: "Place of birth", text: $app.horoscope.placeOfBirth, placeholder: "Town or city")
            ChartUploadButton(fileName: $app.horoscope.uploadedChart, dashed: c.bd, filled: c.pri)
            FieldLabel(label: "Who can see my chart") {
                SegmentedChoice(options: Horoscope.Visibility.allCases.map { ($0, $0.rawValue) },
                                selection: $app.horoscope.visibility, accessibilityLabel: "Who can see my chart")
            }
            Button("Save horoscope") {
                Task {
                    try? await app.services.account.save(app.horoscope)
                    await app.refreshChart()
                    app.showToast("Horoscope saved. Match scores updated.")
                }
            }
            .buttonStyle(.ld(.primary))
        }
    }

    private func fact(_ key: String, _ value: String) -> some View {
        let c = theme.colors
        return VStack(spacing: 6) {
            Text(key).textStyle(theme.type.badge).foregroundStyle(c.mut)
            Text(value).textStyle(theme.type.fact).foregroundStyle(c.gold).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// "Upload your horoscope" target. Picking a real file comes with the
/// network layer; for now it toggles a sample file name.
struct ChartUploadButton: View {
    @Binding var fileName: String?
    var dashed: Color
    var filled: Color
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let has = fileName != nil
        Button { fileName = has ? nil : "horoscope_sahan.pdf" } label: {
            HStack(spacing: 12) {
                Image(has ? .document : .upload)
                    .font(.system(size: 19))
                    .foregroundStyle(has ? c.pfg : c.pri)
                    .frame(width: 42, height: 42)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(has ? c.pri : c.pop))
                VStack(alignment: .leading, spacing: 3) {
                    Text(fileName ?? "Upload your horoscope").textStyle(theme.type.bodyMedium).foregroundStyle(c.fg)
                    Text(has ? "Uploaded · tap to remove" : "A photo or PDF of your written chart (optional)")
                        .textStyle(theme.type.body).foregroundStyle(c.mut)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(has ? c.card : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(has ? filled : dashed, style: StrokeStyle(lineWidth: has ? 1 : 1.5, dash: has ? [] : [5, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
