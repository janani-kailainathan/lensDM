import SwiftUI

/// Settings › Download my data: one file, made by the server, to save or send.
struct DownloadDataView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var file: URL?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        FormPage {
            GroupedSection(footer: tr("The file opens in any web browser. It has your profile, birth details, posts, matches and the messages you sent in it, so keep it private.")) {
                if let file {
                    ShareLink(item: file) {
                        FormRow(icon: "square.and.arrow.up", tone: .brand, title: tr("Save or send the file"))
                    }
                } else {
                    Button { Task { await prepare() } } label: {
                        FormRow(icon: "arrow.down.to.line", tone: .brand, title: working ? tr("Preparing…") : tr("Prepare my data"))
                    }
                    .buttonStyle(.plain)
                    .disabled(working)
                }
            }
            if let problem {
                Text(problem).textStyle(theme.type.label).foregroundStyle(theme.colors.err).listRowBackground(Color.clear)
            }
        }
        .pageHeader(tr("Download my data"))
        .onDisappear { // the copy stays only where the person saved it
            if let file { try? FileManager.default.removeItem(at: file) }
            file = nil
        }
    }

    private func prepare() async {
        (working, problem) = (true, nil)
        defer { working = false }
        do {
            let data = try await app.services.account.exportData()
            let url = URL.temporaryDirectory.appending(path: "LensDM data.html")
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            file = url
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}
