import SwiftUI

/// Horoscope › My chart: birth details, the systems to read the chart
/// with, a section per chosen system, the written chart, and who can see
/// it. Grouped lists, as in the design.
struct MyHoroscopeForm: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var saving = false

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        let ready = !app.isLive || (app.horoscope.isComplete && app.hasPreference)
        // A chart that was saved before stays, with who can see it.
        let hasDetails = !app.isNonBeliever || app.hasChart
        VStack(alignment: .leading, spacing: 28) {
            if hasDetails {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Birth details").textStyle(theme.type.footnote).foregroundStyle(c.mut)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 4)
                        autoBadge
                    }
                    .padding(.horizontal, 16)
                    if app.isLive {
                        GroupedSection(footer: tr("Your date of birth is in Edit Profile. Even a few minutes can change a chart, so use the time on your birth certificate.")) {
                            FormRow(title: tr("Date of birth"), value: app.horoscope.dateOfBirth.text(date: .abbreviated))
                            BirthRows()
                        }
                    } else {
                    GroupedSection {
                        FormDateRow(title: tr("Date of birth"), selection: $app.horoscope.dateOfBirth, range: ...Date.now)
                        FormDateRow(title: tr("Time of birth"), selection: $app.horoscope.timeOfBirth, mode: .time)
                        TextRow(title: tr("Place of birth"), text: $app.horoscope.placeOfBirth, prompt: tr("Town or city"))
                        TextRow(title: tr("Name at birth"), text: $app.horoscope.nameAtBirth)
                    }
                    }
                }
            }
            GroupedSection(header: tr("Preferred horoscope"), uppercaseHeader: false) {
                SystemRows()
            }
            if app.hasChart {
                // The saved details, not what is being typed above.
                ForEach(app.chosenSystems) { system in
                    HoroscopeSection(system: system, chart: app.myChart, horoscope: app.saved?.horoscope?.details ?? app.horoscope)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            if !app.isLive { ChartUploadButton(fileName: $app.horoscope.uploadedChart) }
            if hasDetails {
                GroupedSection(header: tr("Who can see my chart"), uppercaseHeader: false) {
                    ForEach(Horoscope.Visibility.allCases, id: \.self) { v in
                        CheckRow(title: tr(word: v.rawValue), isOn: app.horoscope.visibility == v) { app.horoscope.visibility = v }
                    }
                }
                Button(saving ? "Working out your charts…" : "Save horoscope") {
                    saving = true
                    Task {
                        if await app.saveHoroscope() {
                            app.showToast(app.isLive ? tr("Horoscope saved") : "Horoscope saved. Match scores updated.")
                        }
                        saving = false
                    }
                }
                .buttonStyle(.ld(.primary, enabled: ready && !saving))
                .disabled(!ready || saving)
            }
        }
        .animation(.smooth(duration: 0.24), value: app.horoscope.systems)
        .onChange(of: app.horoscope.dateOfBirth) { Task { await app.refreshChart() } }
        .onChange(of: app.horoscope.nameAtBirth) { Task { await app.refreshChart() } }
    }

    private var autoBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold))
            Text("Auto-calculates charts").font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(theme.colors.onGoldContainer)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(theme.colors.goldContainer))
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
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button { fileName = has ? nil : "horoscope_sahan.pdf" } label: {
            HStack(spacing: 12) {
                Image(has ? .document : .upload)
                    .font(.system(size: 20))
                    .foregroundStyle(has ? c.pfg : c.pri)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(has ? c.pri : c.priContainer))
                VStack(alignment: .leading, spacing: 2) {
                    Text(fileName ?? "Upload your horoscope").textStyle(theme.type.bodyStrong).foregroundStyle(c.fg)
                    Text(has ? "Uploaded · tap to remove" : "A photo or PDF of your written chart (optional)")
                        .textStyle(theme.type.label).foregroundStyle(c.mut)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(shape.fill(c.card))
            .overlay(shape.strokeBorder(has ? c.pri : c.bdStrong, style: StrokeStyle(lineWidth: 1, dash: has ? [] : [5, 4])))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}
