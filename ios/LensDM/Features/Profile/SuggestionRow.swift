import SwiftUI

/// A form row that opens a list to search. What isn't in the list can be typed.
struct SuggestionRow: View {
    let title: String
    let list: [Suggestion]
    @Binding var text: String
    /// The server's limit.
    var limit = 60
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var choosing = false

    var body: some View {
        Button { choosing = true } label: {
            FormRow(title: title, value: text.isEmpty ? tr("Choose") : Suggestion.exact(text, in: list)?.shown(in: app.language) ?? text,
                    accessory: .chevron)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $choosing) {
            SuggestionPicker(title: title, list: list, limit: limit, text: $text).sheetThemed(theme)
        }
    }
}

private struct SuggestionPicker: View {
    let title: String
    let list: [Suggestion]
    let limit: Int
    @Binding var text: String
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var searching = false

    var body: some View {
        let typed = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        let isNew = !typed.isEmpty && Suggestion.exact(typed, in: list) == nil
        NavigationStack {
            List {
                if typed.isEmpty, !text.isEmpty {
                    row(tr("Not set"), isOn: false, value: "")
                    if Suggestion.exact(text, in: list) == nil { row(text, isOn: true, value: text) }
                }
                ForEach(Suggestion.search(typed, in: list)) { s in
                    row(s.shown(in: app.language), isOn: s.name == text, value: s.name)
                }
                if isNew { row(tr("Use “\(typed)”"), isOn: false, value: typed) }
            }
            .scrollContentBackground(.hidden)
            .background(theme.colors.bg.ignoresSafeArea())
            .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search or type your own"))
            .onSubmit(of: .search) {
                // Ella is not Wellawaya: with only similar ones, the person picks.
                guard !typed.isEmpty else { return }
                if let same = Suggestion.exact(typed, in: list) { choose(same.name) }
                else if Suggestion.search(typed, in: list).isEmpty { choose(typed) }
            }
            .onAppear { searching = list.count > 20 } // a short list is quicker to read
            .onChange(of: searching) { _, still in
                if !still { dismiss() } // the search's own close button closes the list too
            }
            .submitLabel(.done)
            .autocorrectionDisabled()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
    }

    private func row(_ shown: String, isOn: Bool, value: String) -> some View {
        CheckRow(title: shown, isOn: isOn) { choose(value) }
            .listRowBackground(theme.colors.card)
    }

    private func choose(_ value: String) {
        text = value
        dismiss()
    }
}

/// The community, from the list that match preferences use: a free text would
/// fit nobody's preferences.
struct CommunityRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        FormPickerRow(title: tr("Community"), selection: $app.me.community, options: options) { $0.isEmpty ? tr("Not set") : tr(word: $0) }
    }

    /// Also one that was typed before there was a list.
    private var options: [String] {
        let mine = app.me.community, all = [""] + MyProfile.communities
        return all.contains(mine) ? all : [mine] + all
    }
}

/// The height in feet and inches, with centimetres.
struct HeightRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        FormPickerRow(title: tr("Height"), selection: $app.me.height, options: options) { text in
            guard let cm = Height.centimetres(text) else { return text.isEmpty ? tr("Not set") : text }
            return "\(text) · \(cm) cm"
        }
    }

    private var options: [String] {
        let mine = app.me.height, all = [""] + (48...84).map { "\($0 / 12)' \($0 % 12)\"" }
        return all.contains(mine) ? all : [mine] + all
    }
}
