import SwiftUI

/// Settings › Hidden words. The settings page saves them.
struct HiddenWordsView: View {
    static let limit = 50, lengthLimit = 40

    @Environment(AppModel.self) private var app
    @State private var new = ""
    @FocusState private var focused: Bool

    var body: some View {
        let words = app.prefs.hiddenWords
        FormPage {
            GroupedSection(footer: tr("Posts with one of these words in the caption stay out of your feed. Nobody is told.")) {
                HStack {
                    TextField("Word or phrase", text: $new)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(word.isEmpty || words.count >= Self.limit)
                }
            }
            if !words.isEmpty {
                GroupedSection {
                    ForEach(words, id: \.self) { w in
                        HStack {
                            Text(w)
                            Spacer()
                            Button("Remove", systemImage: "minus.circle.fill", role: .destructive) {
                                withAnimation { app.prefs.hiddenWords.removeAll { $0 == w } }
                            }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(w)")
                        }
                    }
                }
            }
        }
        .pageHeader(tr("Hidden words"))
    }

    /// As the server keeps it.
    private var word: String {
        String(new.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased().unicodeScalars.prefix(Self.lengthLimit))
    }

    private func add() {
        guard !word.isEmpty, app.prefs.hiddenWords.count < Self.limit else { return }
        if !app.prefs.hiddenWords.contains(word) { withAnimation { app.prefs.hiddenWords.insert(word, at: 0) } }
        new = ""
        focused = true
    }
}
