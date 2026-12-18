import SwiftUI

// The design's settings and forms: grouped cards with 12pt corners, 44pt
// rows, small grey section headers and grey values. Built on a ScrollView
// rather than `Form`/`List`, whose iOS 26 rows and corners are larger than
// the design's.

/// A scrolling page of grouped sections: 16pt side margins, 30pt between
/// sections.
struct FormPage<Content: View>: View {
    var spacing: CGFloat = 30
    var topPadding: CGFloat = 12
    var horizontalPadding: CGFloat = 16
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, topPadding)
                .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(theme.colors.bg.ignoresSafeArea())
    }
}

/// One row of a grouped section: an optional icon tile, a label (and
/// subtitle), an optional grey value, then a chevron or a check.
struct FormRow: View {
    enum Accessory { case none, chevron, check }

    var icon: String? = nil
    var tone: Tone = .neutral
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var titleColor: Color? = nil
    var accessory: Accessory = .none
    var centered = false
    var language: AppLanguage? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        HStack(spacing: 12) {
            if let icon { SettingsIcon(systemName: icon, tone: tone) }
            HStack(spacing: 8) {
                if centered { Spacer(minLength: 0) }
                VStack(alignment: centered ? .center : .leading, spacing: 1) {
                    Text(title)
                        .textStyle(theme.type.body)
                        .environment(\.scriptLanguage, language ?? .english)
                        .foregroundStyle(titleColor ?? c.fg)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle).textStyle(theme.type.footnote).foregroundStyle(c.mut)
                    }
                }
                Spacer(minLength: centered ? 0 : 8)
                if let value, !value.isEmpty {
                    Text(value).textStyle(theme.type.body).foregroundStyle(c.mut).lineLimit(1)
                }
                switch accessory {
                case .none: EmptyView()
                case .chevron: FormChevron()
                case .check:
                    Image(.check).font(.system(size: 17, weight: .semibold)).foregroundStyle(c.pri)
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The grey chevron at the end of a row that opens a page.
struct FormChevron: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Image(.chevronRight)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(theme.colors.mut.opacity(0.6))
            .accessibilityHidden(true)
    }
}

/// A row that opens a page.
struct FormLinkRow<Destination: View>: View {
    var icon: String? = nil
    var tone: Tone = .neutral
    let title: String
    var value: String? = nil
    @ViewBuilder var destination: Destination

    var body: some View {
        NavigationLink { destination } label: {
            FormRow(icon: icon, tone: tone, title: title, value: value, accessory: .chevron)
        }
        .buttonStyle(.plain)
    }
}

/// A row with a switch.
struct FormToggleRow: View {
    var icon: String? = nil
    var tone: Tone = .neutral
    let title: String
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            if let icon { SettingsIcon(systemName: icon, tone: tone) }
            Toggle(isOn: $isOn) {
                Text(title).textStyle(theme.type.body).foregroundStyle(theme.colors.fg).lineLimit(1)
            }
            .tint(theme.colors.ok)
            .padding(.vertical, 6)
        }
        .frame(minHeight: 44)
    }
}

/// A label with a grey value and ⌃⌄ that opens a menu of options.
struct FormPickerRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        HStack(spacing: 12) {
            Text(title).textStyle(theme.type.body).foregroundStyle(c.fg).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 8)
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.self) { Text(label($0)).tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(label(selection)).textStyle(theme.type.body).lineLimit(1)
                    Image(.unfold).font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(c.mut)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(title)
            .accessibilityValue(label(selection))
        }
    }
}

/// A label with a date or time in grey and a calendar or clock icon. Tapping
/// it opens the picker under the row.
struct FormDateRow: View {
    enum Mode { case date, time }

    let title: String
    @Binding var selection: Date
    var mode: Mode = .date
    var range: PartialRangeThrough<Date>? = nil
    @State private var open = false
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.colors
        VStack(spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { open.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(title).textStyle(theme.type.body).foregroundStyle(c.fg).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(formatted).textStyle(theme.type.body).monospacedDigit()
                        .foregroundStyle(open ? c.pri : c.mut).lineLimit(1)
                    Image(systemName: mode == .date ? "calendar" : "clock")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(open ? c.pri : c.fg)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(formatted)
            if open {
                Group {
                    if mode == .date {
                        if let range {
                            DatePicker(title, selection: $selection, in: range, displayedComponents: .date)
                        } else {
                            DatePicker(title, selection: $selection, displayedComponents: .date)
                        }
                    } else {
                        DatePicker(title, selection: $selection, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                    }
                }
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(c.pri)
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
    }

    private var formatted: String {
        switch mode {
        case .date: selection.formatted(.dateTime.day().month(.abbreviated).year())
        case .time: selection.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
        }
    }
}

/// A multi-line text box on a card, like a grouped section with one row.
struct FormTextArea: View {
    let placeholder: String
    @Binding var text: String
    var height: CGFloat = 120
    @Environment(\.theme) private var theme

    var body: some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .textStyle(theme.type.body)
            .foregroundStyle(theme.colors.fg)
            .lineLimit(3...8)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.colors.card))
    }
}

// MARK: - Page header

extension View {
    /// The design's page header: a plain blue back chevron, a 17pt
    /// semibold title and an optional plain text button on the right
    /// (no Liquid Glass circles or capsules).
    func pageHeader(_ title: String, onBack: (() -> Void)? = nil, trailing: PageHeaderAction? = nil) -> some View {
        modifier(PageHeader(title: title, onBack: onBack, trailing: trailing))
    }
}

/// A text button on the right of a page header, e.g. Done.
struct PageHeaderAction {
    let title: String
    let action: () -> Void
}

private struct PageHeader: ViewModifier {
    let title: String
    let onBack: (() -> Void)?
    let trailing: PageHeaderAction?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    PlainBackButton { if let onBack { onBack() } else { dismiss() } }
                }
                .sharedBackgroundVisibility(.hidden)
                if let trailing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(trailing.title, action: trailing.action)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(theme.colors.pri)
                            .buttonStyle(.plain)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
    }
}

/// The blue back chevron with no background.
struct PlainBackButton: View {
    var label = "Back"
    var color: Color? = nil
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(.back)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(color ?? theme.colors.pri)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Tab title

extension View {
    /// The design's tab header: a 34pt bold title on the left (with an
    /// optional button on the right) pinned at the top, fading into the
    /// screen as content scrolls under it. Replaces the system large title,
    /// which sits a row lower.
    func tabTitle<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        modifier(TabTitle(title: title, trailing: trailing()))
    }
}

private struct TabTitle<Trailing: View>: ViewModifier {
    let title: String
    let trailing: Trailing
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaBar(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    Text(title)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(0.34)
                        .foregroundStyle(theme.colors.fg)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    trailing
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 16)
                .padding(.top, 7)
                .padding(.bottom, 6)
                .background {
                    LinearGradient(stops: [.init(color: theme.colors.bg, location: 0.82), .init(color: theme.colors.bg.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top)
                }
            }
    }
}

// MARK: - Tab bar

extension View {
    /// Hides the tab bar while this view is on screen, as the design does on
    /// pages pushed over a tab (Settings, Edit Profile, Discover, chat…).
    func hidesTabBar(_ hidden: Bool = true) -> some View {
        modifier(TabBarHider(hidden: hidden))
    }
}

private struct TabBarHider: ViewModifier {
    let hidden: Bool
    @Environment(AppModel.self) private var app
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { app.setTabBarHidden(id, hidden) }
            .onDisappear { app.setTabBarHidden(id, false) }
            .onChange(of: hidden) { _, h in app.setTabBarHidden(id, h) }
    }
}
