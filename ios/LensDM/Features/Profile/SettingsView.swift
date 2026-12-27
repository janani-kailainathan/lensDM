import SwiftUI

/// Me › Settings: an iOS-style settings list.
struct SettingsView: View {
    let onEdit: () -> Void
    let onVerify: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(ThemeStore.self) private var themeStore
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var confirmsDelete = false

    var body: some View {
        @Bindable var app = app
        @Bindable var store = themeStore
        let c = theme.colors
        let prefs = app.prefs
        let status = app.verification.status
        FormPage {
            GroupedSection {
                Button(action: onEdit) {
                    HStack(spacing: 14) {
                        Avatar(initial: app.me.initial, tint: Color(hex: app.me.tint.a), size: 60,
                               photo: app.me.photos.first?.url)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.me.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(c.fg)
                            Text("@\(app.me.handle) · Edit profile").textStyle(theme.type.label).foregroundStyle(c.mut)
                        }
                        Spacer()
                        FormChevron()
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            GroupedSection(header: tr("Account"), separatorInset: 58) {
                Button(action: onVerify) {
                    FormRow(icon: status == .verified ? Icon.verified.rawValue : "checkmark.shield.fill",
                            tone: .verified, title: tr("Verification"),
                            value: status.label,
                            accessory: .chevron)
                }
                .buttonStyle(.plain)
                if let plan = app.plan {
                    Button { app.showsPlan = true } label: {
                        FormRow(icon: "creditcard.fill", tone: plan.info?.grace == true ? .warning : .brand, title: tr("Plan"),
                                value: plan.info?.short, accessory: .chevron)
                    }
                    .buttonStyle(.plain)
                }
                if app.isLive {
                    FormRow(icon: "person.badge.key.fill", tone: .brand, title: tr("You sign in with"),
                            value: app.saved?.logins.joined(separator: ", "))
                } else { // nobody has a phone number or password at launch
                    soonRow("phone.fill", .verified, "Phone number", "+94 77 ••• 4521")
                    soonRow("key.fill", .neutral, "Password & security")
                    soonRow("link", .brand, "Linked sign-ins", "Google")
                }
                FormLinkRow(icon: "translate", tone: .gold, title: tr("Language"), value: app.language.native) {
                    ChoicePage(title: tr("Language"), options: AppLanguage.allCases, label: \.native, selection: $app.language)
                }
            }

            GroupedSection(header: tr("Matching"), footer: app.isLive ? tr("You see how well your horoscopes fit on the profiles of these people.") : "Only people who fit these show match scores in your feed.",
                           separatorInset: 58) {
                FormLinkRow(icon: "heart.fill", tone: .brand, title: tr("Looking for"), value: tr(word: app.me.seeking.rawValue)) {
                    ChoicePage(title: tr("Looking for"), options: PartnerRole.allCases, label: { tr(word: $0.rawValue) }, selection: $app.me.seeking)
                        .onChange(of: app.me.seeking) {
                            Task {
                                await app.saveSeeking()
                                await app.refreshChart()
                            }
                        }
                }
                Button { app.openMyChart() } label: {
                    FormRow(icon: "cloud.moon.fill", tone: .gold, title: tr("Horoscope"),
                            value: app.chosenSystems.map(\.name).joined(separator: ", "),
                            accessory: .chevron)
                }
                .buttonStyle(.plain)
                FormLinkRow(icon: "slider.horizontal.3", tone: .neutral, title: tr("Match preferences"),
                            value: app.matchPreferences.summary) { MatchPreferencesView() }
                if !app.isLive {
                    FormLinkRow(icon: "video.fill", tone: .brand, title: "Blind date",
                                value: prefs.blindDateAvailable ? "\(prefs.blindDateMinutes) min calls" : "Off") {
                        BlindDateSettings()
                    }
                }
            }

            GroupedSection(header: tr("Privacy"),
                           footer: prefs.paused
                               ? tr("Your profile is hidden from the feed. Chats you already have stay open.")
                               : tr("Pause to hide your profile without deleting anything."),
                           separatorInset: 58) {
                FormLinkRow(icon: "checkmark.message.fill", tone: .verified, title: tr("Who can send me interests"),
                            value: contactLabel(prefs.contact)) {
                    ChoicePage(title: tr("Who can send me interests"), options: app.isLive ? [.verified, .fits] : SettingsPrefs.Contact.allCases,
                               label: contactLabel, selection: $app.prefs.contact)
                }
                FormLinkRow(icon: "circle.inset.filled", tone: .verified, title: tr("Activity status"),
                            value: prefs.showActivity ? tr("On") : tr("Off")) {
                    TogglePage(title: tr("Activity status"), label: tr("Show when I'm active"), isOn: $app.prefs.showActivity,
                               footer: tr("People you've matched with can see when you were last active. Turn this off and you won't see theirs either."))
                }
                if app.hasChart {
                    FormLinkRow(icon: "eye.fill", tone: .gold, title: tr("Who can see my chart"),
                                value: tr(word: app.horoscope.visibility.rawValue)) {
                        ChoicePage(title: tr("Who can see my chart"), options: Horoscope.Visibility.allCases, label: { tr(word: $0.rawValue) },
                                   selection: $app.horoscope.visibility)
                            .onChange(of: app.horoscope.visibility) { _, v in Task { await app.saveChartVisibility(v) } }
                    }
                }
                FormLinkRow(icon: "lock.fill", tone: .neutral, title: tr("Profile visibility"),
                            value: tr(word: prefs.visibility.rawValue)) {
                    ChoicePage(title: tr("Profile visibility"), options: SettingsPrefs.Visibility.allCases, label: { tr(word: $0.rawValue) },
                               selection: $app.prefs.visibility)
                }
                if app.isLive {
                    FormLinkRow(icon: "nosign", tone: .danger, title: tr("Blocked accounts"), value: nil) { BlockedPeopleView() }
                } else {
                    soonRow("nosign", .danger, "Blocked accounts", "\(prefs.blocked.count)")
                }
                FormLinkRow(icon: "minus.circle.fill", tone: .warning, title: tr("Hidden words"),
                            value: "\(prefs.hiddenWords.count)") { HiddenWordsView() }
                FormToggleRow(icon: "pause.circle.fill", tone: .neutral, title: tr("Pause my profile"), isOn: $app.prefs.paused)
                    .onChange(of: prefs.paused) { _, on in app.showToast(on ? tr("Profile paused") : tr("Your profile is visible again")) }
            }

            GroupedSection(header: tr("Notifications"),
                           footer: app.notifier?.permission == .denied ? tr("Notifications are off for LensDM in your iPhone's Settings.")
                               : tr("In quiet hours, from 10 pm to 7 am, notifications make no sound."),
                           separatorInset: 58) {
                if let notifier = app.notifier, notifier.permission == .notDetermined || notifier.permission == .denied {
                    Button {
                        if notifier.permission == .denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            openURL(url)
                        } else {
                            Task { await notifier.ask() }
                        }
                    } label: {
                        FormRow(icon: "bell.badge.fill", tone: .brand, title: tr("Turn on notifications"), accessory: .chevron)
                    }
                    .buttonStyle(.plain)
                }
                FormToggleRow(icon: "heart.fill", tone: .brand, title: tr("Interests and matches"), isOn: $app.prefs.notifyInterests)
                FormToggleRow(icon: "message.fill", tone: .verified, title: tr("Messages"), isOn: $app.prefs.notifyMessages)
                if !app.isLive {
                    FormToggleRow(icon: "cloud.moon.fill", tone: .gold, title: "Daily horoscope", isOn: $app.prefs.notifyHoroscope)
                }
                FormToggleRow(icon: "moon.zzz.fill", tone: .neutral, title: tr("Quiet hours"), isOn: $app.prefs.quietHours)
            }

            if app.isLive { GroupedSection(header: tr("Posts"), separatorInset: 58) {
                FormLinkRow(icon: "square.and.pencil", tone: .warning, title: tr("Drafts"), value: "\(app.drafts.drafts.count)") {
                    DraftsView { app.createRequest = CreateRequest(mode: .normal, draft: $0) }
                }
            } } else { GroupedSection(header: "Content", separatorInset: 58) {
                FormLinkRow(icon: "cellularbars", tone: .neutral, title: "Video and data",
                            value: prefs.dataSaver ? "Data saver on" : nil) {
                    TogglePage(title: "Video and Data", label: "Data saver", isOn: $app.prefs.dataSaver,
                               footer: "Videos load at a lower quality on mobile data and don't play ahead.")
                }
                soonRow("square.and.pencil", .warning, "Drafts", "0")
                soonRow("bookmark.fill", .brand, "Saved posts", "0")
            } }

            GroupedSection(header: tr("Appearance"), footer: tr("Automatic follows your phone's light or dark setting."),
                           separatorInset: 58) {
                ForEach(ThemeStore.Appearance.allCases) { a in
                    Button { store.appearance = a } label: {
                        FormRow(icon: a == .system ? "circle.lefthalf.filled" : a == .dark ? "moon.fill" : "sun.max.fill",
                                tone: a == .system ? .neutral : a == .dark ? .brand : .gold,
                                title: a.label, accessory: store.appearance == a ? .check : .none)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(store.appearance == a ? [.isSelected] : [])
                }
            }

            GroupedSection(header: tr("Safety"), separatorInset: 58) {
                FormLinkRow(icon: "cross.case.fill", tone: .verified, title: tr("Safety tips")) { SafetyTipsView() }
                if app.isLive {
                    FormLinkRow(icon: "flag.fill", tone: .warning, title: tr("Report history")) { ReportHistoryView() }
                } else { soonRow("flag.fill", .warning, "Report history", "0") }
            }

            GroupedSection(header: tr("Support"), separatorInset: 58) {
                FormLinkRow(icon: "questionmark.circle.fill", tone: .neutral, title: tr("Help")) { HelpView() }
                webRow("doc.text.fill", tr("Terms of use"), "terms")
                webRow("hand.raised.fill", tr("Privacy policy"), "privacy")
                FormRow(icon: "info.circle.fill", tone: .neutral, title: tr("Version"), value: AppConfig.version)
            }

            GroupedSection(header: tr("Your data"), separatorInset: 58) {
                FormLinkRow(icon: "arrow.down.to.line", tone: .brand, title: tr("Download my data")) { DownloadDataView() }
                Button { confirmsDelete = true } label: {
                    FormRow(icon: "trash.fill", tone: .danger, title: tr("Delete account"), titleColor: c.err,
                            accessory: .chevron)
                }
                .buttonStyle(.plain)
                .alert("Delete your account?", isPresented: $confirmsDelete) {
                    Button("Cancel", role: .cancel) {}
                    Button("Delete account", role: .destructive) { Task { await app.deleteAccount() } }
                } message: {
                    Text("Your profile, photos, matches and messages will be erased. This can't be undone. An Apple subscription is not cancelled by this: cancel it in your iPhone's Settings.")
                }
            }

            GroupedSection {
                Button { Task { await app.signOut() } } label: {
                    FormRow(title: tr("Sign out"), titleColor: c.err, centered: true)
                }
                .buttonStyle(.plain)
            }
        }
        .pageHeader(tr("Settings"))
        // Saves shortly after the last change, so quick taps make one request.
        .task(id: app.accountSettings) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { await app.saveSettings() }
        }
        // Leaving the page at once doesn't lose the last change.
        .onDisappear { Task { await app.saveSettings() } }
        .tint(c.pri)
    }

    private func contactLabel(_ contact: SettingsPrefs.Contact) -> String {
        guard app.isLive else { return tr(word: contact.rawValue) }
        return contact == .fits ? tr("People who fit my preferences") : tr(word: "All verified") // others can't send any
    }

    /// A row that opens a page of the website.
    private func webRow(_ symbol: String, _ label: String, _ path: String) -> some View {
        Button { openURL(AppConfig.websiteURL.appending(path: path)) } label: {
            FormRow(icon: symbol, tone: .neutral, title: label, accessory: .chevron)
        }
        .buttonStyle(.plain)
    }

    /// A row whose page isn't built yet: says so when tapped.
    private func soonRow(_ symbol: String, _ tone: Tone, _ label: String, _ value: String? = nil) -> some View {
        Button { app.showToast("\(label) is not built yet") } label: {
            FormRow(icon: symbol, tone: tone, title: label, value: value, accessory: .chevron)
        }
        .buttonStyle(.plain)
    }
}

/// Pick one option from a list (Settings sub-pages).
struct ChoicePage<Value: Hashable>: View {
    let title: String
    let options: [Value]
    let label: (Value) -> String
    @Binding var selection: Value

    var body: some View {
        FormPage {
            GroupedSection {
                ForEach(options, id: \.self) { option in
                    CheckRow(title: label(option), isOn: selection == option) { selection = option }
                }
            }
        }
        .pageHeader(title)
    }
}

/// One switch with a note under it (Settings sub-pages).
private struct TogglePage: View {
    let title: String
    let label: String
    @Binding var isOn: Bool
    let footer: String

    var body: some View {
        FormPage {
            GroupedSection(footer: footer) {
                FormToggleRow(title: label, isOn: $isOn)
            }
        }
        .pageHeader(title)
    }
}

/// Settings › Blind date.
private struct BlindDateSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        FormPage {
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
    }
}
