import SwiftUI

/// A grouped section. In a `FormPage` it is a native `Section` (system
/// header, rows, separators and footer). Elsewhere, such as cards within a
/// profile or the horoscope tab, it draws the same look as a card: a small
/// grey header, rows separated by hairlines, and an optional footer.
struct GroupedSection<Content: View>: View {
    var header: String? = nil
    var footer: String? = nil
    /// Uppercase headers (settings, onboarding) or as written (Edit Profile,
    /// My chart).
    var uppercaseHeader = true
    /// Leading inset of the hairline between rows on a card (a form lines
    /// separators up with the text by itself).
    var separatorInset: CGFloat = 16
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme
    @Environment(\.inNativeForm) private var inForm

    var body: some View {
        if inForm { formSection } else { card }
    }

    private var formSection: some View {
        Section {
            content.listRowBackground(theme.colors.card)
        } header: {
            if let header {
                Text(header).textCase(uppercaseHeader ? .uppercase : nil)
            }
        } footer: {
            if let footer { Text(footer) }
        }
    }

    private var card: some View {
        let c = theme.colors
        return VStack(alignment: .leading, spacing: 7) {
            if let header {
                Text(header)
                    .textStyle(uppercaseHeader ? theme.type.sectionHeader : theme.type.footnote)
                    .foregroundStyle(c.mut)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                        row
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if i < rows.count - 1 {
                                    Rectangle().fill(c.bd).frame(height: 0.5).padding(.leading, separatorInset)
                                }
                            }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let footer {
                Text(footer)
                    .textStyle(theme.type.footnote)
                    .foregroundStyle(c.mut)
                    .padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The coloured 30pt tile in front of a settings row, in one of the
/// palette's tones, with the glyph in that tone's foreground colour.
struct SettingsIcon: View {
    let systemName: String
    let tone: Tone
    var size: CGFloat = 30
    @Environment(\.theme) private var theme

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.56, weight: .medium))
            .foregroundStyle(theme.colors.onTone(tone))
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).fill(theme.colors.tone(tone)))
            .accessibilityHidden(true)
    }
}

/// A thin rounded bar filled to `fraction`.
struct ProgressBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 4
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { g in
            Capsule().fill(theme.colors.fill)
                .overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: g.size.width * min(max(fraction, 0), 1))
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
