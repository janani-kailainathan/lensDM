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
        TextPage(title: "Help", items: [
            .init("How does matching work?", "Open someone's profile and send an interest. If they accept, you are matched: you see each other's full names and can chat. You can send 10 interests in 24 hours."),
            .init("Why can't I send an interest?", "Both of you must be verified. Verify yourself in Settings › Verification. If someone said no or unmatched you, wait 30 days before you ask them again."),
            .init("How does verification work?", "Send photos of your national identity card or passport and a short video of yourself. A person checks them within 24 hours. We erase the photos and the video 30 days after the decision."),
            .init("What do the horoscope scores mean?", "Each system you chose compares your birth details with theirs in its own way, so there is no single score. They are information, not advice. Ask your family's astrologer about anything important."),
            .init("Who sees my birth time?", "Your matches see your charts, and someone who knows charts can work out roughly when you were born. In Settings › Who can see my chart you can allow all verified people."),
            .init("How do I hide my profile?", "Turn on Settings › Pause my profile. Your matches can still chat with you."),
            .init("How do I stop paying?", "Cancel the subscription in Settings › Plan, or in your iPhone's Settings. Deleting your LensDM account does not cancel it."),
        ]) {
            GroupedSection(footer: "Our email address is at the top of the privacy policy.") {
                Button { openURL(AppConfig.websiteURL.appending(path: "privacy")) } label: {
                    FormRow(icon: "envelope.fill", tone: .brand, title: "Write to us", accessory: .chevron)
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
        TextPage(title: "Safety tips", items: [
            .init("Check that they are verified", "A verified person showed us their ID and a video of themselves. It proves who they are, not that they are honest or free to marry. Ask your own questions."),
            .init("Never send money", "Whatever the reason: a hospital bill, a visa, a gift stuck at customs, an investment. Report anyone who asks."),
            .init("Keep private things private", "Don't share your ID number, bank details, passwords or codes sent to your phone. Don't send photos you would not want others to see."),
            .init("Stay in the app at first", "Reports and blocks only work here. Be careful with someone who quickly wants to move to another app."),
            .init("Meet in a public place", "Tell your family or a friend where you are going and with whom, and arrange your own way home."),
            .init("Involve your families", "Speak to their family, and check what they told you about work, studies and earlier marriages, before you agree to anything."),
            .init("Report and block", "Use the ⋯ menu on a post, profile or chat. We never tell the person who reported them."),
        ]) {
            GroupedSection(header: "In danger now?") {
                call("Police emergency", "119")
                call("Women's help line", "1938")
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
