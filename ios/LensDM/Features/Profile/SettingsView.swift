import SwiftUI

/// Me › Settings. For now: appearance and colour palette.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = themeStore
        let c = theme.colors
        VStack(spacing: 0) {
            SheetHeader(title: "Settings")
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    FieldLabel(label: "Appearance") {
                        SegmentedChoice(options: ThemeStore.Appearance.allCases.map { ($0, $0.label) },
                                        selection: $store.appearance, accessibilityLabel: "Appearance")
                    }

                    FieldLabel(label: "Colour palette") {
                        VStack(spacing: 10) {
                            ForEach(PaletteSet.all) { set in
                                let on = set.id == store.paletteID
                                Button { store.paletteID = set.id } label: {
                                    HStack(spacing: 12) {
                                        swatches(set)
                                        Text(set.name).textStyle(theme.type.bodyMedium).foregroundStyle(c.fg)
                                        Spacer()
                                        Circle()
                                            .strokeBorder(on ? c.pri : c.bd, lineWidth: 2)
                                            .frame(width: 22, height: 22)
                                            .overlay { if on { Circle().fill(c.pri).frame(width: 10, height: 10) } }
                                    }
                                    .padding(14)
                                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(on ? c.pri : c.bd, lineWidth: on ? 2 : 1))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(on ? [.isSelected] : [])
                            }
                        }
                    }

                    Text("Palettes live in DesignSystem/Palettes. Add a file there and list it in PaletteSet.all to try a new one.")
                        .textStyle(theme.type.label)
                        .foregroundStyle(c.mut)

                    Button("See onboarding again") {
                        dismiss()
                        app.onboardingStep = 0
                        withAnimation { app.phase = .onboarding }
                    }
                    .buttonStyle(.ld(.secondary))
                }
                .padding(16)
            }
        }
        .background(c.card.ignoresSafeArea())
        .ldSheet(height: 520)
    }

    private func swatches(_ set: PaletteSet) -> some View {
        let p = set.palette(for: themeStore.appearance.scheme)
        return HStack(spacing: -6) {
            ForEach(Array([p.pri, p.gold, p.bg, p.pop].enumerated()), id: \.offset) { _, color in
                Circle().fill(color).frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(theme.colors.bd, lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}
