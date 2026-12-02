import SwiftUI

/// A segmented choice, e.g. Male / Female or Porondam / Porutham / Both.
struct SegmentedChoice<Value: Hashable>: View {
    enum Look {
        /// Card background, selected item on the raised fill (dark forms).
        case inset
        /// Soft background, selected item raised in brand colour (onboarding).
        case raised
    }

    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    var look: Look = .inset
    var accessibilityLabel: String = ""
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .textStyle(theme.type.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(on ? (look == .raised ? c.pri : c.fg) : c.mut)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(look == .raised ? c.card : c.pop)
                                    .shadow(color: look == .raised ? .black.opacity(0.12) : .clear, radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous)
                .fill(look == .raised ? c.pop : c.card)
        )
        .overlay {
            if look == .inset {
                RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous)
                    .strokeBorder(c.bd, lineWidth: 1)
            }
        }
        .animation(.easeOut(duration: 0.15), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A pill-shaped toggle chip (interests, hashtags).
struct Chip: View {
    let label: String
    var isOn: Bool
    var showsCheck = false
    var height: CGFloat = 44
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Button(action: action) {
            HStack(spacing: 6) {
                if showsCheck && isOn {
                    Image(.check).font(.system(size: 14, weight: .semibold))
                }
                Text(label).textStyle(height < 44 ? theme.type.label : theme.type.bodyMedium)
            }
            .foregroundStyle(isOn ? c.pfg : c.fg)
            .padding(.horizontal, height < 44 ? 13 : 16)
            .frame(height: height)
            .background(Capsule().fill(isOn ? c.pri : c.card))
            .overlay(Capsule().strokeBorder(isOn ? c.pri : c.bd, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

/// A labelled text field in the app's style.
struct LabeledField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var axis: Axis = .horizontal
    /// Label in the main text colour (onboarding) rather than muted.
    var strong = false
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .textStyle(theme.type.label)
                .foregroundStyle(strong ? c.fg : c.mut)
            TextField(placeholder, text: $text, axis: axis)
                .textStyle(theme.type.body)
                .foregroundStyle(c.fg)
                .lineLimit(axis == .vertical ? 2...5 : 1...1)
                .padding(.horizontal, 12)
                .padding(.vertical, axis == .vertical ? 12 : 0)
                .frame(minHeight: theme.metrics.field)
                .background(RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous).fill(c.card))
                .overlay(RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
        }
    }
}

/// A label above any control, styled like `LabeledField`.
struct FieldLabel<Content: View>: View {
    let label: String
    var strong = false
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .textStyle(theme.type.label)
                .foregroundStyle(strong ? theme.colors.fg : theme.colors.mut)
            content
        }
    }
}

/// A box styled like a text field, for pickers (date, time, menu).
struct FieldBox<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        content
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: theme.metrics.field, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous).fill(theme.colors.card))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.radiusM, style: .continuous).strokeBorder(theme.colors.bd, lineWidth: 1))
    }
}

/// An on/off switch in the brand colour.
struct LDSwitch: View {
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .tint(theme.colors.pri)
    }
}
