import SwiftUI

/// Me › Settings: an iOS-style settings list.
struct SettingsView: View {
    let onEdit: () -> Void
    let onVerify: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        @Bindable var store = themeStore
        let c = theme.colors
        let prefs = app.prefs
        let status = app.verification.status
        FormPage {
            Button(action: onEdit) {
                HStack(spacing: 14) {
                    Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.me.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(c.fg)
                        Text("@\(app.me.handle) · Edit profile").textStyle(theme.type.label).foregroundStyle(c.mut)
                    }
                    Spacer()
                    FormChevron()
                }
                .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.card))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            GroupedSection(header: "Account", separatorInset: 58) {
                Button(action: onVerify) {
                    FormRow(icon: status == .verified ? Icon.verified.rawValue : "checkmark.shield.fill",
                            tint: Color(hex: status == .verified ? 0x007AFF : 0x34C759), title: "Verification",
                            value: status == .verified ? "Verified" : status == .pending ? "In review" : "Not verified",
                            accessory: .chevron)
                }
                .buttonStyle(.plain)
                soonRow("phone.fill", 0x34C759, "Phone number", "+94 77 ••• 4521")
                soonRow("key.fill", 0x8E8E93, "Password & security")
                soonRow("link", 0x007AFF, "Linked sign-ins", "Google")
                FormLinkRow(icon: "translate", tint: Color(hex: 0x5856D6), title: "Language", value: app.language.native) {
                    ChoicePage(title: "Language", options: AppLanguage.allCases, label: \.native, selection: $app.language)
                }
            }

            GroupedSection(header: "Matching", footer: "Only people who fit these show match scores in your feed.",
                           separatorInset: 58) {
                FormLinkRow(icon: "heart.fill", tint: Color(hex: 0xFF2D55), title: "Looking for", value: app.me.seeking.rawValue) {
                    ChoicePage(title: "Looking for", options: PartnerRole.allCases, label: \.rawValue, selection: $app.me.seeking)
                        .onChange(of: app.me.seeking) { Task { await app.refreshChart() } }
                }
                Button { app.tab = .horoscope } label: {
                    FormRow(icon: "cloud.moon.fill", tint: Color(hex: 0x5E5CE6), title: "Horoscope",
                            value: HoroscopeSystem.allCases.filter(app.horoscope.systems.contains).map(\.name).joined(separator: ", "),
                            accessory: .chevron)
                }
                .buttonStyle(.plain)
                soonRow("slider.horizontal.3", 0x007AFF, "Match preferences", "24–32")
                FormLinkRow(icon: "video.fill", tint: Color(hex: 0xAF52DE), title: "Blind date",
                            value: prefs.blindDateAvailable ? "\(prefs.blindDateMinutes) min calls" : "Off") {
                    BlindDateSettings()
                }
            }

            GroupedSection(header: "Privacy",
                           footer: prefs.paused
                               ? "Your profile is hidden from the feed, Discover and matches. Chats you already have stay open."
                               : "Pause to hide your profile without deleting anything.",
                           separatorInset: 58) {
                FormLinkRow(icon: "checkmark.message.fill", tint: Color(hex: 0x34C759), title: "Who can contact me",
                            value: prefs.contact.rawValue) {
                    ChoicePage(title: "Who can contact me", options: SettingsPrefs.Contact.allCases, label: \.rawValue,
                               selection: $app.prefs.contact)
                }
                FormLinkRow(icon: "circle.inset.filled", tint: Color(hex: 0x34C759), title: "Activity status",
                            value: prefs.showActivity ? "On" : "Off") {
                    TogglePage(title: "Activity Status", label: "Show when I'm active", isOn: $app.prefs.showActivity,
                               footer: "People you've matched with can see when you were last active. Turn this off and you won't see theirs either.")
                }
                FormLinkRow(icon: "eye.fill", tint: Color(hex: 0x007AFF), title: "Who can see my chart",
                            value: app.horoscope.visibility.rawValue) {
                    ChoicePage(title: "Who can see my chart", options: Horoscope.Visibility.allCases, label: \.rawValue,
                               selection: $app.horoscope.visibility)
                }
                FormLinkRow(icon: "lock.fill", tint: Color(hex: 0x007AFF), title: "Profile visibility",
                            value: prefs.visibility.rawValue) {
                    ChoicePage(title: "Profile visibility", options: SettingsPrefs.Visibility.allCases, label: \.rawValue,
                               selection: $app.prefs.visibility)
                }
                soonRow("nosign", 0xFF3B30, "Blocked accounts", "\(prefs.blocked.count)")
                soonRow("minus.circle.fill", 0xFF9500, "Hidden words", "\(prefs.hiddenWords.count)")
                FormToggleRow(icon: "pause.circle.fill", tint: Color(hex: 0x8E8E93), title: "Pause my profile", isOn: $app.prefs.paused)
                    .onChange(of: prefs.paused) { _, on in app.showToast(on ? "Profile paused" : "Your profile is visible again") }
            }

            GroupedSection(header: "Notifications", separatorInset: 58) {
                FormToggleRow(icon: "heart.fill", tint: Color(hex: 0xFF2D55), title: "Interests and matches", isOn: $app.prefs.notifyInterests)
                FormToggleRow(icon: "message.fill", tint: Color(hex: 0x34C759), title: "Messages", isOn: $app.prefs.notifyMessages)
                FormToggleRow(icon: "cloud.moon.fill", tint: Color(hex: 0x5E5CE6), title: "Daily horoscope", isOn: $app.prefs.notifyHoroscope)
                FormToggleRow(icon: "moon.zzz.fill", tint: Color(hex: 0x5856D6), title: "Quiet hours", isOn: $app.prefs.quietHours)
            }

            GroupedSection(header: "Content", separatorInset: 58) {
                FormLinkRow(icon: "cellularbars", tint: Color(hex: 0x34C759), title: "Video and data",
                            value: prefs.dataSaver ? "Data saver on" : nil) {
                    TogglePage(title: "Video and Data", label: "Data saver", isOn: $app.prefs.dataSaver,
                               footer: "Videos load at a lower quality on mobile data and don't play ahead.")
                }
                soonRow("square.and.pencil", 0xFF9500, "Drafts", "0")
                soonRow("bookmark.fill", 0x007AFF, "Saved posts", "0")
            }

            GroupedSection(header: "Appearance", footer: "Automatic follows your phone's light or dark setting.",
                           separatorInset: 58) {
                ForEach(ThemeStore.Appearance.allCases) { a in
                    Button { store.appearance = a } label: {
                        FormRow(icon: a == .system ? "circle.lefthalf.filled" : a == .dark ? "moon.fill" : "sun.max.fill",
                                tint: Color(hex: a == .system ? 0x8E8E93 : a == .dark ? 0x1C1C1E : 0xFF9500),
                                title: a.label, accessory: store.appearance == a ? .check : .none)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(store.appearance == a ? [.isSelected] : [])
                }
                FormLinkRow(icon: "paintpalette.fill", tint: Color(hex: 0xFF2D55), title: "Colour palette",
                            value: themeStore.paletteSet.name) { PalettePage() }
            }

            GroupedSection(header: "Safety", separatorInset: 58) {
                soonRow("cross.case.fill", 0x34C759, "Safety tips")
                soonRow("flag.fill", 0xFF9500, "Report history", "0")
            }

            GroupedSection(header: "Support", separatorInset: 58) {
                soonRow("questionmark.circle.fill", 0x8E8E93, "Help")
                soonRow("doc.text.fill", 0x8E8E93, "Terms and privacy")
                soonRow("info.circle.fill", 0x8E8E93, "About LensDM", "1.0")
            }

            GroupedSection(header: "Your data", separatorInset: 58) {
                Button {
                    app.prefs.dataRequested = true
                    app.showToast("We'll email you a copy within 48 hours")
                } label: {
                    FormRow(icon: "arrow.down.to.line", tint: Color(hex: 0x007AFF), title: "Download my data",
                            value: prefs.dataRequested ? "Requested" : nil)
                }
                .buttonStyle(.plain)
                Button { app.showToast("Deleting an account is not built yet") } label: {
                    FormRow(icon: "trash.fill", tint: Color(hex: 0xFF3B30), title: "Delete account", titleColor: c.err,
                            accessory: .chevron)
                }
                .buttonStyle(.plain)
            }

            GroupedSection {
                Button {
                    app.onboardingStep = 0
                    withAnimation { app.phase = .onboarding }
                } label: {
                    FormRow(title: "Sign out", titleColor: c.err, centered: true)
                }
                .buttonStyle(.plain)
            }
        }
        .pageHeader("Settings")
        .hidesTabBar()
        .tint(c.pri)
    }

    /// A row whose page isn't built yet: says so when tapped.
    private func soonRow(_ symbol: String, _ tint: UInt32, _ label: String, _ value: String? = nil) -> some View {
        Button { app.showToast("\(label) is not built yet") } label: {
            FormRow(icon: symbol, tint: Color(hex: tint), title: label, value: value, accessory: .chevron)
        }
        .buttonStyle(.plain)
    }
}

/// Pick one option from a list (Settings sub-pages).
struct ChoicePage<Value: Hashable>: View {
    let title: String
    let options: [Value]
    let label: KeyPath<Value, String>
    @Binding var selection: Value

    var body: some View {
        FormPage(topPadding: 20) {
            GroupedSection {
                ForEach(options, id: \.self) { option in
                    CheckRow(title: option[keyPath: label], isOn: selection == option) { selection = option }
                }
            }
        }
        .pageHeader(title)
        .hidesTabBar()
    }
}

/// One switch with a note under it (Settings sub-pages).
private struct TogglePage: View {
    let title: String
    let label: String
    @Binding var isOn: Bool
    let footer: String

    var body: some View {
        FormPage(topPadding: 20) {
            GroupedSection(footer: footer) {
                FormToggleRow(title: label, isOn: $isOn)
            }
        }
        .pageHeader(title)
        .hidesTabBar()
    }
}

/// Settings › Blind date.
private struct BlindDateSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        FormPage(topPadding: 20) {
            GroupedSection(footer: app.prefs.blindDateAvailable
                           ? "People who fit your match preferences can be matched with you for a video call."
                           : "You will not be matched into blind date calls. You can still start one yourself.") {
                FormToggleRow(title: "Available for blind dates", isOn: $app.prefs.blindDateAvailable)
            }
            GroupedSection(header: "Call length") {
                ForEach([3, 5, 10], id: \.self) { m in
                    CheckRow(title: "\(m) minutes", isOn: app.prefs.blindDateMinutes == m) { app.prefs.blindDateMinutes = m }
                }
            }
            GroupedSection(header: "Safety",
                           footer: "Calls are never recorded. If something inappropriate is detected, the call ends and the other person is reported.") {
                FormToggleRow(title: "End calls automatically if unsafe", isOn: .constant(true))
            }
        }
        .pageHeader("Blind Date")
        .hidesTabBar()
    }
}

/// Settings › Colour palette: the swappable palettes.
private struct PalettePage: View {
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var store = themeStore
        let c = theme.colors
        FormPage(topPadding: 20) {
            GroupedSection(footer: "Palettes live in DesignSystem/Palettes. Add a file there and list it in PaletteSet.all to try a new one. Fonts stay the same.") {
                ForEach(PaletteSet.all) { set in
                    let on = set.id == store.paletteID
                    Button { store.paletteID = set.id } label: {
                        HStack(spacing: 12) {
                            swatches(set)
                            Text(set.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                            Spacer()
                            if on { Image(.check).fontWeight(.semibold).foregroundStyle(c.pri) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }
        }
        .pageHeader("Colour Palette")
        .hidesTabBar()
    }

    private func swatches(_ set: PaletteSet) -> some View {
        let p = set.palette(for: themeStore.scheme)
        return HStack(spacing: -6) {
            ForEach(Array([p.pri, p.gold, p.bg, p.pop].enumerated()), id: \.offset) { _, color in
                Circle().fill(color).frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(theme.colors.bd, lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}
