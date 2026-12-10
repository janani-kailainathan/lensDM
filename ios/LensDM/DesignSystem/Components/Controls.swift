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
extension EnvironmentValues {
    /// Fill of text fields and `FieldBox`es. `nil` uses the card colour; a
    /// card full of fields sets the screen background instead.
    @Entry var fieldFill: Color? = nil
}

struct LabeledField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""
    var axis: Axis = .horizontal
    /// Lines a multi-line field shows before it grows.
    var minLines = 2
    /// Label in the main text colour (onboarding) rather than muted.
    var strong = false
    @Environment(\.theme) private var theme
    @Environment(\.fieldFill) private var fieldFill

    var body: some View {
        let c = theme.colors
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .textStyle(theme.type.label)
                .foregroundStyle(strong ? c.fg : c.mut)
            TextField(placeholder, text: $text, axis: axis)
                .textStyle(theme.type.body)
                .foregroundStyle(c.fg)
                .lineLimit(axis == .vertical ? minLines...5 : 1...1)
                .padding(.horizontal, 16)
                .padding(.vertical, axis == .vertical ? 12 : 0)
                .frame(minHeight: theme.metrics.field)
                .background(RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous).fill(fieldFill ?? c.card))
                .overlay(RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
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
    @Environment(\.fieldFill) private var fieldFill

    var body: some View {
        content
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: theme.metrics.field, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous).fill(fieldFill ?? theme.colors.card))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous).strokeBorder(theme.colors.bd, lineWidth: 1))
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

/// Pill-card choices: each option is a card; the selected one gets a soft
/// brand tint, a brand border and a check. Used for "I am", "Mother
/// tongue" and "Looking for".
struct ChoiceCards<Value: Hashable>: View {
    typealias Option = ChoiceOption<Value>

    let options: [Option]
    @Binding var selection: Value
    var arrangement: ChoiceCard.Arrangement = .spread
    var accessibilityLabel = ""

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                ChoiceCard(option: option.content, on: on, arrangement: arrangement) {
                    guard !on else { return }
                    Haptics.tap()
                    selection = option.value
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .animation(.easeOut(duration: 0.16), value: selection)
    }
}

/// Pill cards where any number can be on, in a two-column grid. At least
/// one always stays on.
struct MultiChoiceCards<Value: Hashable>: View {
    let options: [ChoiceOption<Value>]
    @Binding var selection: Set<Value>
    var accessibilityLabel = ""
    @Environment(\.dynamicTypeSize) private var dynamicType

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
                            count: dynamicType.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(options, id: \.value) { option in
                let on = selection.contains(option.value)
                ChoiceCard(option: option.content, on: on, arrangement: .spread) {
                    if on {
                        guard selection.count > 1 else { Haptics.warning(); return }
                        selection.remove(option.value)
                    } else {
                        selection.insert(option.value)
                    }
                    Haptics.tap()
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
        .animation(.easeOut(duration: 0.16), value: selection)
    }
}

/// One option of `ChoiceCards` or `MultiChoiceCards`.
struct ChoiceOption<Value: Hashable> {
    let value: Value
    let label: String
    /// A second line under the label, such as "Sinhala".
    var detail: String? = nil
    var mark: ChoiceCard.Mark? = nil

    var content: ChoiceCard.Content { .init(label: label, detail: detail, mark: mark) }
}

/// A pill card: a soft brand tint, brand border and check when on.
struct ChoiceCard: View {
    enum Mark {
        case symbol(Icon)
        /// A text glyph, for marks SF Symbols doesn't have (♂, ♀).
        case glyph(String)
    }

    enum Arrangement {
        /// Mark and label on the left, check on the right (two columns).
        case spread
        /// Check and label centred (three or more columns).
        case centered
    }

    struct Content {
        let label: String
        var detail: String?
        var mark: Mark?
    }

    let option: Content
    let on: Bool
    var arrangement: Arrangement = .spread
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        let shape = RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous)
        Button(action: action) {
            Group {
                switch arrangement {
                case .spread:
                    HStack(spacing: 8) {
                        if let mark = option.mark { markView(mark) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.label).textStyle(theme.type.labelStrong)
                            if let detail = option.detail {
                                Text(detail).textStyle(theme.type.caption).foregroundStyle(on ? c.pri : c.mut)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(.checkCircle).font(.system(size: 17)).foregroundStyle(c.pri).opacity(on ? 1 : 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, option.detail == nil ? 0 : 10)
                case .centered:
                    HStack(spacing: 5) {
                        if on { Image(.checkCircle).font(.system(size: 15)).foregroundStyle(c.pri) }
                        Text(option.label).textStyle(theme.type.labelStrong)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(on ? c.onPriContainer : c.mut)
            .frame(maxWidth: .infinity, minHeight: theme.metrics.field)
            .background(shape.fill(on ? c.priContainer : c.card))
            .overlay(shape.strokeBorder(on ? c.pri : c.bd, lineWidth: 1))
            .shadow(color: .black.opacity(on ? 0.06 : 0), radius: 2, y: 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.label)
        .accessibilityValue(option.detail ?? "")
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    @ViewBuilder
    private func markView(_ mark: Mark) -> some View {
        let color = on ? theme.colors.pri : theme.colors.mut
        switch mark {
        case let .symbol(icon): Image(icon).font(.system(size: 16)).foregroundStyle(color)
        case let .glyph(text): Text(text).font(.system(size: 17, weight: .semibold)).foregroundStyle(color)
        }
    }
}

/// A field that opens a menu of options, with ⇅ on the right.
struct MenuField: View {
    @Binding var selection: String
    let options: [String]
    var accessibilityLabel = ""
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Menu {
            Picker(accessibilityLabel, selection: $selection) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack {
                Text(selection).textStyle(theme.type.body).foregroundStyle(c.fg)
                Spacer()
                Image(.unfold).font(.system(size: 14, weight: .medium)).foregroundStyle(c.mut)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: theme.metrics.field)
            .background(RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous).fill(c.card))
            .overlay(RoundedRectangle(cornerRadius: theme.metrics.radiusField, style: .continuous).strokeBorder(c.bd, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(selection)
    }
}
