import SwiftUI

// Settings and forms, built on stock iOS: `Form` with its own sections,
// rows, separators, pickers and navigation (see "Design rule" in the iOS
// README). Surfaces use the palette's colours; the tint is the brand red.

extension EnvironmentValues {
    /// True inside a `FormPage`, where sections and rows are native `Form`
    /// rows rather than cards in a scrolling page.
    @Entry var inNativeForm = false
}

/// A page of grouped sections: a native inset-grouped `Form`.
struct FormPage<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        Form { content }
            .scrollContentBackground(.hidden)
            .background(theme.colors.bg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .tapClosesKeyboard()
            .environment(\.inNativeForm, true)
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
    @Environment(\.inNativeForm) private var inForm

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
                        .rowText()
                    if let subtitle {
                        Text(subtitle).textStyle(theme.type.footnote).foregroundStyle(c.mut)
                    }
                }
                Spacer(minLength: centered ? 0 : 8)
                if let value, !value.isEmpty {
                    Text(value).textStyle(theme.type.body).foregroundStyle(c.mut)
                        .rowText().multilineTextAlignment(.trailing)
                }
                switch accessory {
                case .none: EmptyView()
                case .chevron: FormChevron()
                case .check:
                    Image(.check).font(.system(size: 17, weight: .semibold)).foregroundStyle(c.pri)
                }
            }
            // A form gives rows their own height and padding.
            .padding(.vertical, inForm ? 0 : 10)
        }
        .frame(maxWidth: .infinity, minHeight: inForm ? nil : 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension View {
    /// The text of a row: one line in English. Tamil and Sinhala are often
    /// longer, so they may take a second line, or shrink a little.
    func rowText() -> some View { modifier(RowText()) }
}

private struct RowText: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        let english = app.language == .english
        content.lineLimit(english ? 1 : 2).minimumScaleFactor(english ? 1 : 0.8)
    }
}

/// The grey chevron at the end of a row that opens a page without a
/// `NavigationLink` (which draws its own).
struct FormChevron: View {
    var body: some View {
        Image(.chevronRight)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

/// A row that opens a page; the form draws the chevron.
struct FormLinkRow<Destination: View>: View {
    var icon: String? = nil
    var tone: Tone = .neutral
    let title: String
    var value: String? = nil
    @ViewBuilder var destination: Destination

    var body: some View {
        NavigationLink { destination } label: {
            FormRow(icon: icon, tone: tone, title: title, value: value)
        }
    }
}

/// A row with a switch. Switches stay green, as on iOS.
struct FormToggleRow: View {
    var icon: String? = nil
    var tone: Tone = .neutral
    let title: String
    @Binding var isOn: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let icon { SettingsIcon(systemName: icon, tone: tone) }
                Text(title).textStyle(theme.type.body).foregroundStyle(theme.colors.fg).rowText()
            }
        }
        .tint(theme.colors.ok)
    }
}

/// A label with the chosen value and ⌃⌄ that opens a menu: a native menu
/// picker.
struct FormPickerRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    @Environment(\.theme) private var theme

    var body: some View {
        Picker(selection: $selection) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
        } label: {
            Text(title).textStyle(theme.type.body).foregroundStyle(theme.colors.fg)
        }
        .pickerStyle(.menu)
    }
}

/// A label with a date or time: a native compact date picker.
struct FormDateRow: View {
    enum Mode { case date, time }

    let title: String
    @Binding var selection: Date
    var mode: Mode = .date
    var range: PartialRangeThrough<Date>? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        let components: DatePickerComponents = mode == .date ? .date : .hourAndMinute
        Group {
            if let range {
                DatePicker(selection: $selection, in: range, displayedComponents: components) { label }
            } else {
                DatePicker(selection: $selection, displayedComponents: components) { label }
            }
        }
        .datePickerStyle(.compact)
        .environment(\.locale, mode == .date ? Language.pickerLocale : Language.locale)
    }

    private var label: some View {
        Text(title).textStyle(theme.type.body).foregroundStyle(theme.colors.fg)
    }
}

/// A multi-line text box: a row of its own in a form, or a card elsewhere.
struct FormTextArea: View {
    let placeholder: String
    @Binding var text: String
    var height: CGFloat = 120
    @Environment(\.theme) private var theme
    @Environment(\.inNativeForm) private var inForm

    var body: some View {
        let field = TextField(placeholder, text: $text, axis: .vertical)
            .textStyle(theme.type.body)
            .foregroundStyle(theme.colors.fg)
            .lineLimit(4...8)
        if inForm {
            field
        } else {
            field
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.colors.card))
        }
    }
}

// MARK: - Page header

extension View {
    /// A pushed page's navigation bar: an inline title, the system back
    /// button (or a back button with a custom action) and an optional
    /// button on the right, e.g. Done.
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

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(onBack != nil)
            .toolbar {
                if let onBack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back", systemImage: Icon.back.rawValue, action: onBack)
                    }
                }
                if let trailing {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(trailing.title, action: trailing.action)
                    }
                }
            }
    }
}

// MARK: - Tab title

extension View {
    /// A tab's root screen: the system large title, with optional buttons
    /// on the right of the navigation bar.
    func tabTitle<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) -> some View {
        modifier(TabTitle(title: title, trailing: trailing()))
    }
}

private struct TabTitle<Trailing: View>: ViewModifier {
    let title: String
    let trailing: Trailing

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { trailing }
            }
    }
}

// MARK: - Tab bar

extension View {
    /// Hides the tab bar while this view is on screen. Stock iOS keeps the
    /// tab bar on pushed pages; only a chat hides it, for its composer.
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
