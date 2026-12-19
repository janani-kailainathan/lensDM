import SwiftUI

// Controls are the system's (Picker, Toggle, DatePicker, TextField): see
// FormKit.swift and "Design rule" in the iOS README. The chip is the one
// the system has no match for: multi-select tags such as interests.

/// A pill-shaped toggle chip (interests, hashtags).
struct Chip: View {
    let label: String
    var isOn: Bool
    var showsCheck = false
    var height: CGFloat = 36
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        Button(action: action) {
            HStack(spacing: 5) {
                if showsCheck && isOn {
                    Image(.check).font(.system(size: 14, weight: .semibold))
                }
                Text(label)
                    .textStyle(isOn ? theme.type.labelStrong : theme.type.label)
                    .fontWeight(isOn ? .semibold : .medium)
            }
            .foregroundStyle(isOn ? c.onPriContainer : c.fg)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(Capsule().fill(isOn ? c.priContainer : c.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}
