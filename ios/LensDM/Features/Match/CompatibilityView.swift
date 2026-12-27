import SwiftUI

/// How a real person fits, one section for each system the user chose.
struct CompatibilityView: View {
    let compatibility: Compatibility
    let name: String
    /// Set where the profile isn't open already.
    var onProfile: (() -> Void)? = nil
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let c = theme.colors
        NavigationStack {
            FormPage {
                ForEach(compatibility.results) { result in
                    GroupedSection(header: result.system.name, uppercaseHeader: false) {
                        if result.isUnsupported {
                            Text("This system can't compare the two of you.").textStyle(theme.type.body).foregroundStyle(c.mut)
                        } else {
                            HStack {
                                Text(result.verdict.label).textStyle(theme.type.bodyStrong).foregroundStyle(result.verdict.color(c))
                                Spacer()
                                Text(result.scoreText).textStyle(theme.type.bodyStrong).monospacedDigit().foregroundStyle(c.fg)
                            }
                            .accessibilityElement(children: .combine)
                            ForEach(result.warnings, id: \.self) { warning in
                                Label(warning, systemImage: "exclamationmark.triangle.fill")
                                    .textStyle(theme.type.label).foregroundStyle(c.warn)
                            }
                            if !result.factors.isEmpty {
                                DisclosureGroup(tr("All \(result.factors.count) poruthams")) {
                                    ForEach(result.factors) { factor in row(factor) }
                                }
                                .textStyle(theme.type.body)
                                .tint(c.pri)
                            }
                        }
                    }
                }
                Text("A guide from the birth details you both gave, not a final word. The systems work differently, so their scores can't be added up.")
                    .textStyle(theme.type.footnote).foregroundStyle(c.mut)
                    .listRowBackground(Color.clear)
            }
            .navigationTitle("You & \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaBar(edge: .bottom) {
                if let onProfile {
                    Button("See profile", action: onProfile)
                        .buttonStyle(.ld(.primary))
                        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ factor: Compatibility.Factor) -> some View {
        let c = theme.colors
        let (label, symbol, color): (String, String, Color) = switch factor.grade {
        case .good: (tr("Match"), "checkmark.circle.fill", c.ok)
        case .medium: (tr("Partly"), "circle.lefthalf.filled", c.mut)
        case .none: (tr("No match"), "xmark.circle.fill", c.warn)
        }
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(factor.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                Text(factor.meaning).textStyle(theme.type.footnote).foregroundStyle(c.mut)
            }
            Spacer()
            Label(label, systemImage: symbol).textStyle(theme.type.labelStrong).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Compatibility.Verdict {
    func color(_ c: Palette) -> Color {
        switch self {
        case .good: c.ok
        case .fair: c.fg
        case .weak, .consult: c.warn
        }
    }
}
