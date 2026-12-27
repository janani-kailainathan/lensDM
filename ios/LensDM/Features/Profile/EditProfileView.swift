import SwiftUI

/// Me › Edit Profile: verification, biodata, and who the user is looking for.
struct EditProfileView: View {
    let onVerify: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        FormPage {
            GroupedSection { verificationRow }

            if app.isLive { PhotosSection() }

            GroupedSection(header: tr("About you"),
                           footer: app.isLocked ? tr("Your name, birthday and gender were checked with your ID and can't change.") : nil,
                           uppercaseHeader: false) {
                NameRows()
                FormPickerRow(title: tr("I am"), selection: $app.me.gender, options: MyProfile.Gender.allCases) { tr(word: $0.rawValue) }
                    .disabled(app.isLocked)
                FormDateRow(title: tr("Date of birth"), selection: $app.horoscope.dateOfBirth, range: ...Date.now)
                    .disabled(app.isLocked)
                TextRow(title: tr("Height"), text: $app.me.height, prompt: "5' 6\"")
                FormPickerRow(title: tr("Religion"), selection: $app.me.community, options: communities) { $0.isEmpty ? tr("Not set") : tr(word: $0) }
                FormPickerRow(title: tr("Mother tongue"), selection: $app.me.tongue, options: [nil] + MyProfile.Tongue.allCases) { t in
                    guard let t else { return tr("Not set") }
                    let name = tr(word: t.rawValue)
                    return name == t.native ? name : "\(name) · \(t.native)"
                }
            }

            GroupedSection(header: tr("Work and education"), uppercaseHeader: false) {
                TextRow(title: tr("Education"), text: $app.me.education, prompt: tr("Degree, school"))
                TextRow(title: tr("Profession"), text: $app.me.job, prompt: tr("What you do"), content: .jobTitle)
                TextRow(title: tr("Lives in"), text: $app.me.city, prompt: tr("City"), content: .addressCity)
            }

            GroupedSection(header: tr("About me"), footer: tr("Shown on your profile to people who fit what they're looking for."),
                           uppercaseHeader: false) {
                FormTextArea(placeholder: tr("A few lines about you"), text: $app.me.bio)
            }

            GroupedSection(header: tr("Looking for"), uppercaseHeader: false) {
                ForEach(PartnerRole.allCases) { role in
                    CheckRow(title: tr(word: role.rawValue), isOn: app.me.seeking == role) { app.me.seeking = role }
                }
            }
        }
        .pageHeader(tr("Edit Profile"), trailing: PageHeaderAction(title: tr("Done")) {
            guard !saving else { return }
            saving = true
            Task {
                if await app.saveProfile() {
                    app.showToast(tr("Profile saved"))
                    dismiss()
                    await app.refreshChart()
                }
                saving = false
            }
        })
        .onChange(of: app.me.seeking) { Task { await app.refreshChart() } }
        .tint(c.pri)
    }

    /// The list to choose from, and what was typed at sign-up.
    private var communities: [String] {
        let mine = app.me.community
        return MyProfile.communities.contains(mine) ? MyProfile.communities : [mine] + MyProfile.communities
    }

    private var verificationRow: some View {
        let c = theme.colors
        let status = app.verification.status
        let (symbol, tone, title, sub): (String, Tone, String, String) = switch status {
        case .verified: (Icon.verified.rawValue, .verified, tr("Verified member"), tr("Your ID has been checked."))
        case .pending: ("hourglass", .warning, tr("Verification in review"), tr("We'll let you know within 24 hours."))
        case .rejected: ("exclamationmark.shield.fill", .warning, tr("ID not accepted"), app.verification.rejection ?? tr("Please try again."))
        case .none: ("exclamationmark.shield.fill", .warning, tr("Not verified yet"), tr("Get a badge and show up first in matches."))
        }
        return HStack(spacing: 12) {
            SettingsIcon(systemName: symbol, tone: tone)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).textStyle(theme.type.body).foregroundStyle(c.fg)
                Text(sub).textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            Spacer(minLength: 8)
            if status == .none || status == .rejected {
                Button(status == .none ? "Verify" : "Try again", action: onVerify)
                    .buttonStyle(.ld(.primary, size: .compact, fullWidth: false))
            }
        }
        .padding(.vertical, 4)
    }
}

extension MyProfile.Tongue {
    var native: String {
        switch self {
        case .sinhala: "සිංහල"
        case .tamil: "தமிழ்"
        case .english: "English"
        }
    }
}
