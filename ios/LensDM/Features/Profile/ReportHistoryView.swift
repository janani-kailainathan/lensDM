import SwiftUI

/// Settings › Report history.
struct ReportHistoryView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var reports: [LiveSocialService.MyReport]?
    @State private var problem: String?

    var body: some View {
        let c = theme.colors
        FormPage {
            if let reports, !reports.isEmpty {
                GroupedSection(footer: tr("The people you report are not told who did it.")) {
                    ForEach(reports) { report in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("@\(report.handle)").textStyle(theme.type.bodyStrong).foregroundStyle(c.fg).lineLimit(1)
                                Spacer()
                                if let date = ServerTime.date(report.createdAt) {
                                    Text(ChatTime.short(date)).textStyle(theme.type.label).foregroundStyle(c.mut)
                                }
                            }
                            Text(ReportReason(rawValue: report.reason)?.label ?? "").textStyle(theme.type.label).foregroundStyle(c.mut)
                            Text(status(report.status)).textStyle(theme.type.label).foregroundStyle(c.fg)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else if reports != nil {
                note(tr("You haven't reported anyone."))
            } else if let problem {
                note(problem)
                GroupedSection { Button("Try again") { Task { await load() } } }
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .pageHeader(tr("Report history"))
        .task { await load() }
    }

    private func status(_ s: String) -> String {
        switch s {
        case "actioned": tr("We took action. Thank you.")
        case "dismissed": tr("We looked at it and took no action.")
        default: tr("We're looking at it.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).textStyle(theme.type.body).foregroundStyle(theme.colors.mut)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
    }

    private func load() async {
        problem = nil
        do {
            reports = try await app.services.social?.reports() ?? []
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}
