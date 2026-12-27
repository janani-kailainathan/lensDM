import SwiftUI

/// A page of short texts, each with a heading: Help and Safety tips.
private struct TextPage<More: View>: View {
    struct Item: Identifiable {
        let id: String
        let text: String
        init(_ title: String, _ text: String) { (id, self.text) = (title, text) }
    }

    let title: String
    let items: [Item]
    @ViewBuilder var more: More
    @Environment(\.theme) private var theme

    var body: some View {
        FormPage {
            more
            ForEach(items) { item in
                GroupedSection {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.id).textStyle(theme.type.h3).foregroundStyle(theme.colors.fg)
                            .accessibilityAddTraits(.isHeader)
                        Text(item.text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                }
            }
        }
        .pageHeader(title)
    }
}

/// Settings › Help.
struct HelpView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        TextPage(title: tr("Help"), items: [
            .init(tr("How does matching work?"), tr("Open someone's profile and send an interest. If they accept, you are matched: you see each other's full names and can chat. You can send 10 interests in 24 hours.")),
            .init(tr("Why can't I send an interest?"), tr("Both of you must be verified. Verify yourself in Settings › Verification. If someone said no or unmatched you, wait 30 days before you ask them again.")),
            .init(tr("How does verification work?"), tr("Send photos of your national identity card or passport and a short video of yourself. A person checks them within 24 hours. We erase the photos and the video 30 days after the decision.")),
            .init(tr("What do the horoscope scores mean?"), tr("Each system you chose compares your birth details with theirs in its own way, so there is no single score. They are information, not advice. Ask your family's astrologer about anything important.")),
            .init(tr("Who sees my birth time?"), tr("Your matches see your charts, and someone who knows charts can work out roughly when you were born. In Settings › Who can see my chart you can allow all verified people.")),
            .init(tr("How do I hide my profile?"), tr("Turn on Settings › Pause my profile. Your matches can still chat with you.")),
            .init(tr("How do I stop paying?"), tr("Cancel the subscription in Settings › Plan, or in your iPhone's Settings. Deleting your LensDM account does not cancel it.")),
        ]) {
            GroupedSection(footer: tr("Our email address is at the top of the privacy policy.")) {
                Button { openURL(AppConfig.websiteURL.appending(path: "privacy")) } label: {
                    FormRow(icon: "envelope.fill", tone: .brand, title: tr("Write to us"), accessory: .chevron)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Settings › Safety tips.
struct SafetyTipsView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        TextPage(title: tr("Safety tips"), items: [
            .init(tr("Check that they are verified"), tr("A verified person showed us their ID and a video of themselves. It proves who they are, not that they are honest or free to marry. Ask your own questions.")),
            .init(tr("Never send money"), tr("Whatever the reason: a hospital bill, a visa, a gift stuck at customs, an investment. Report anyone who asks.")),
            .init(tr("Keep private things private"), tr("Don't share your ID number, bank details, passwords or codes sent to your phone. Don't send photos you would not want others to see.")),
            .init(tr("Stay in the app at first"), tr("Reports and blocks only work here. Be careful with someone who quickly wants to move to another app.")),
            .init(tr("Meet in a public place"), tr("Tell your family or a friend where you are going and with whom, and arrange your own way home.")),
            .init(tr("Involve your families"), tr("Speak to their family, and check what they told you about work, studies and earlier marriages, before you agree to anything.")),
            .init(tr("Report and block"), tr("Use the ⋯ menu on a post, profile or chat. We never tell the person who reported them.")),
        ]) {
            GroupedSection(header: tr("In danger now?")) {
                call(tr("Police emergency"), "119")
                call(tr("Women's help line"), "1938")
            }
        }
    }

    private func call(_ name: String, _ number: String) -> some View {
        Button { if let url = URL(string: "tel:" + number) { openURL(url) } } label: {
            FormRow(icon: "phone.fill", tone: .danger, title: name, value: number)
        }
        .buttonStyle(.plain)
    }
}
