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
        List {
            Section {
                Button(action: onEdit) {
                    HStack(spacing: 14) {
                        Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 60)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.me.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(c.fg)
                            Text("@\(app.me.handle) · Edit profile").textStyle(theme.type.label).foregroundStyle(c.mut)
                        }
                        Spacer()
                        chevron
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Section("Account") {
                Button(action: onVerify) {
                    row(status == .verified ? Icon.verified.rawValue : "checkmark.shield.fill",
                        status == .verified ? 0x007AFF : 0x34C759, "Verification",
                        status == .verified ? "Verified" : status == .pending ? "In review" : "Not verified", chevron: true)
                }
                .buttonStyle(.plain)
                soonRow("phone.fill", 0x34C759, "Phone number", "+94 77 ••• 4521")
                soonRow("key.fill", 0x8E8E93, "Password & security")
                soonRow("link", 0x007AFF, "Linked sign-ins", "Google")
                NavigationLink {
                    ChoicePage(title: "Language", options: AppLanguage.allCases, label: \.native, selection: $app.language)
                } label: { row("character.bubble.fill", 0x5856D6, "Language", app.language.native) }
            }

            Section {
                NavigationLink {
                    ChoicePage(title: "Looking for", options: PartnerRole.allCases, label: \.rawValue, selection: $app.me.seeking)
                        .onChange(of: app.me.seeking) { Task { await app.refreshChart() } }
                } label: { row("heart.fill", 0xFF2D55, "Looking for", app.me.seeking.rawValue) }
                Button { app.tab = .horoscope } label: {
                    row("moon.stars.fill", 0x5E5CE6, "Horoscope",
                        HoroscopeSystem.allCases.filter(app.horoscope.systems.contains).map(\.name).joined(separator: ", "),
                        chevron: true)
                }
                .buttonStyle(.plain)
                soonRow("slider.horizontal.3", 0x007AFF, "Match preferences", "24–32")
                NavigationLink { BlindDateSettings() } label: {
                    row("video.fill", 0xAF52DE, "Blind date", prefs.blindDateAvailable ? "\(prefs.blindDateMinutes) min calls" : "Off")
                }
            } header: {
                Text("Matching")
            } footer: {
                Text("Only people who fit these show match scores in your feed.")
            }

            Section {
                NavigationLink {
                    ChoicePage(title: "Who can contact me", options: SettingsPrefs.Contact.allCases, label: \.rawValue,
                               selection: $app.prefs.contact)
                } label: { row("checkmark.message.fill", 0x34C759, "Who can contact me", prefs.contact.rawValue) }
                Toggle(isOn: $app.prefs.showActivity) { row("circle.inset.filled", 0x34C759, "Activity status") }
                NavigationLink {
                    ChoicePage(title: "Who can see my chart", options: Horoscope.Visibility.allCases, label: \.rawValue,
                               selection: $app.horoscope.visibility)
                } label: { row("eye.fill", 0x007AFF, "Who can see my chart", app.horoscope.visibility.rawValue) }
                NavigationLink {
                    ChoicePage(title: "Profile visibility", options: SettingsPrefs.Visibility.allCases, label: \.rawValue,
                               selection: $app.prefs.visibility)
                } label: { row("lock.fill", 0x007AFF, "Profile visibility", prefs.visibility.rawValue) }
                soonRow("nosign", 0xFF3B30, "Blocked accounts", "\(prefs.blocked.count)")
                soonRow("minus.circle.fill", 0xFF9500, "Hidden words", "\(prefs.hiddenWords.count)")
                Toggle(isOn: $app.prefs.paused) { row("pause.circle.fill", 0x8E8E93, "Pause my profile") }
                    .onChange(of: prefs.paused) { _, on in app.showToast(on ? "Profile paused" : "Your profile is visible again") }
            } header: {
                Text("Privacy")
            } footer: {
                Text(prefs.paused
                     ? "Your profile is hidden from the feed, Discover and matches. Chats you already have stay open."
                     : "Pause to hide your profile without deleting anything.")
            }

            Section("Notifications") {
                Toggle(isOn: $app.prefs.notifyInterests) { row("heart.fill", 0xFF2D55, "Interests and matches") }
                Toggle(isOn: $app.prefs.notifyMessages) { row("message.fill", 0x34C759, "Messages") }
                Toggle(isOn: $app.prefs.notifyHoroscope) { row("moon.stars.fill", 0x5E5CE6, "Daily horoscope") }
                Toggle(isOn: $app.prefs.quietHours) { row("moon.fill", 0x5856D6, "Quiet hours") }
            }

            Section("Content") {
                Toggle(isOn: $app.prefs.dataSaver) { row("antenna.radiowaves.left.and.right", 0x34C759, "Data saver") }
                soonRow("square.and.pencil", 0xFF9500, "Drafts", "0")
                soonRow("bookmark.fill", 0x007AFF, "Saved posts", "0")
            }

            Section {
                ForEach(ThemeStore.Appearance.allCases) { a in
                    Button { store.appearance = a } label: {
                        HStack {
                            row(a == .system ? "circle.lefthalf.filled" : a == .dark ? "moon.fill" : "sun.max.fill",
                                a == .system ? 0x8E8E93 : a == .dark ? 0x1C1C1E : 0xFF9500, a.label)
                            if store.appearance == a { Image(.check).fontWeight(.semibold).foregroundStyle(c.pri) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(store.appearance == a ? [.isSelected] : [])
                }
                NavigationLink { PalettePage() } label: {
                    row("paintpalette.fill", 0xFF2D55, "Colour palette", themeStore.paletteSet.name)
                }
            } header: {
                Text("Appearance")
            } footer: {
                Text("Automatic follows your phone's light or dark setting.")
            }

            Section("Safety") {
                soonRow("cross.case.fill", 0x34C759, "Safety tips")
                soonRow("flag.fill", 0xFF9500, "Report history", "0")
            }

            Section("Support") {
                soonRow("questionmark.circle.fill", 0x8E8E93, "Help")
                soonRow("doc.text.fill", 0x8E8E93, "Terms and privacy")
                soonRow("info.circle.fill", 0x8E8E93, "About LensDM", "1.0")
            }

            Section("Your data") {
                Button {
                    app.prefs.dataRequested = true
                    app.showToast("We'll email you a copy within 48 hours")
                } label: {
                    row("arrow.down.circle.fill", 0x007AFF, "Download my data", prefs.dataRequested ? "Requested" : nil)
                }
                .buttonStyle(.plain)
                Button { app.showToast("Deleting an account is not built yet") } label: {
                    row("trash.fill", 0xFF3B30, "Delete account", tint: c.err)
                }
                .buttonStyle(.plain)
            }

            Section {
                Button(role: .destructive) {
                    app.onboardingStep = 0
                    withAnimation { app.phase = .onboarding }
                } label: {
                    Text("Sign out").frame(maxWidth: .infinity)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(c.bg.ignoresSafeArea())
        .listRowBackground(c.card)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .tint(c.pri)
    }

    private var chevron: some View {
        Image(.chevronRight).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.colors.mut.opacity(0.6))
    }

    /// An icon tile, a label and an optional value on the right.
    private func row(_ symbol: String, _ tint: UInt32, _ label: String, _ value: String? = nil,
                     tint labelColor: Color? = nil, chevron showsChevron: Bool = false) -> some View {
        let c = theme.colors
        return HStack(spacing: 12) {
            SettingsIcon(systemName: symbol, tint: Color(hex: tint), size: 29)
            Text(label).textStyle(theme.type.body).foregroundStyle(labelColor ?? c.fg).lineLimit(1)
            Spacer(minLength: 8)
            if let value, !value.isEmpty {
                Text(value).textStyle(theme.type.body).foregroundStyle(c.mut).lineLimit(1)
            }
            if showsChevron { chevron }
        }
        .contentShape(Rectangle())
    }

    /// A row whose page isn't built yet: says so when tapped.
    private func soonRow(_ symbol: String, _ tint: UInt32, _ label: String, _ value: String? = nil) -> some View {
        Button { app.showToast("\(label) is not built yet") } label: {
            row(symbol, tint, label, value, chevron: true)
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
    @Environment(\.theme) private var theme

    var body: some View {
        List {
            Section {
                ForEach(options, id: \.self) { option in
                    CheckRow(title: option[keyPath: label], isOn: selection == option) { selection = option }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.colors.bg.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Blind date.
private struct BlindDateSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var app = app
        List {
            Section {
                Toggle("Available for blind dates", isOn: $app.prefs.blindDateAvailable)
            } footer: {
                Text(app.prefs.blindDateAvailable
                     ? "People who fit your match preferences can be matched with you for a video call."
                     : "You will not be matched into blind date calls. You can still start one yourself.")
            }
            Section("Call length") {
                ForEach([3, 5, 10], id: \.self) { m in
                    CheckRow(title: "\(m) minutes", isOn: app.prefs.blindDateMinutes == m) { app.prefs.blindDateMinutes = m }
                }
            }
            Section {
                Toggle("End calls automatically if unsafe", isOn: .constant(true))
            } header: {
                Text("Safety")
            } footer: {
                Text("Calls are never recorded. If something inappropriate is detected, the call ends and the other person is reported.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(theme.colors.bg.ignoresSafeArea())
        .navigationTitle("Blind Date")
        .navigationBarTitleDisplayMode(.inline)
        .tint(theme.colors.ok)
    }
}

/// Settings › Colour palette: the swappable palettes.
private struct PalettePage: View {
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme

    var body: some View {
        @Bindable var store = themeStore
        let c = theme.colors
        List {
            Section {
                ForEach(PaletteSet.all) { set in
                    let on = set.id == store.paletteID
                    Button { store.paletteID = set.id } label: {
                        HStack(spacing: 12) {
                            swatches(set)
                            Text(set.name).textStyle(theme.type.body).foregroundStyle(c.fg)
                            Spacer()
                            if on { Image(.check).fontWeight(.semibold).foregroundStyle(c.pri) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
            } footer: {
                Text("Palettes live in DesignSystem/Palettes. Add a file there and list it in PaletteSet.all to try a new one. Fonts stay the same.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(c.bg.ignoresSafeArea())
        .navigationTitle("Colour Palette")
        .navigationBarTitleDisplayMode(.inline)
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
