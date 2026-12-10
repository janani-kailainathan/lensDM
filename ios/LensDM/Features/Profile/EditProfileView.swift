import SwiftUI

/// Me › Edit Profile: verification, biodata, and who the user is looking for.
struct EditProfileView: View {
    let onVerify: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        let c = theme.colors
        FormPage(spacing: 28, topPadding: 20) {
            GroupedSection { verificationRow }

            GroupedSection(header: "About you", uppercaseHeader: false) {
                TextRow(title: "Name", text: $app.me.name, prompt: "Your full name", content: .name)
                FormPickerRow(title: "I am", selection: $app.me.gender, options: MyProfile.Gender.allCases) { $0.rawValue }
                FormDateRow(title: "Date of birth", selection: $app.horoscope.dateOfBirth, range: ...Date.now)
                TextRow(title: "Height", text: $app.me.height, prompt: "5' 6\"")
                FormPickerRow(title: "Religion", selection: $app.me.community, options: MyProfile.communities) { $0 }
                FormPickerRow(title: "Mother tongue", selection: $app.me.tongue, options: MyProfile.Tongue.allCases) { t in
                    t == .english ? "English" : "\(t.rawValue) · \(t.native)"
                }
            }

            GroupedSection(header: "Work and education", uppercaseHeader: false) {
                TextRow(title: "Education", text: $app.me.education, prompt: "Degree, school")
                TextRow(title: "Profession", text: $app.me.job, prompt: "What you do", content: .jobTitle)
                TextRow(title: "Lives in", text: $app.me.city, prompt: "City", content: .addressCity)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("About me").textStyle(theme.type.footnote).foregroundStyle(c.mut).padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
                FormTextArea(placeholder: "A few lines about you", text: $app.me.bio)
                Text("Shown on your profile to people who fit what they're looking for.")
                    .textStyle(theme.type.footnote).foregroundStyle(c.mut).padding(.horizontal, 16)
            }

            GroupedSection(header: "Looking for", uppercaseHeader: false) {
                ForEach(PartnerRole.allCases) { role in
                    CheckRow(title: role.rawValue, isOn: app.me.seeking == role) { app.me.seeking = role }
                }
            }
        }
        .pageHeader("Edit Profile", trailing: PageHeaderAction(title: "Done") {
            Task {
                try? await app.services.account.save(app.me)
                await app.refreshChart()
            }
            app.showToast("Profile saved")
            dismiss()
        })
        .hidesTabBar()
        .onChange(of: app.me.seeking) { Task { await app.refreshChart() } }
        .tint(c.pri)
    }

    private var verificationRow: some View {
        let c = theme.colors
        let status = app.verification.status
        let (symbol, tint, title, sub): (String, Color, String, String) = switch status {
        case .verified: (Icon.verified.rawValue, Color(hex: 0x34C759), "Verified member", "Your ID has been checked.")
        case .pending: ("hourglass", Color(hex: 0xFF9500), "Verification in review", "We'll let you know within 24 hours.")
        case .none: ("exclamationmark.shield.fill", Color(hex: 0xFF9500), "Not verified yet", "Get a badge and show up first in matches.")
        }
        return HStack(spacing: 12) {
            SettingsIcon(systemName: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).textStyle(theme.type.body).foregroundStyle(c.fg)
                Text(sub).textStyle(theme.type.label).foregroundStyle(c.mut)
            }
            Spacer(minLength: 8)
            if status == .none {
                Button("Verify", action: onVerify)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(c.pfg)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(c.pri))
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 12)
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
