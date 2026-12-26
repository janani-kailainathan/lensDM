import SwiftUI

/// Settings › Match preferences.
struct MatchPreferencesView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let chosen = app.matchPreferences
        // Also one saved before the list changed, so that it can be removed.
        let communities = MyProfile.communities + chosen.communities.filter { !MyProfile.communities.contains($0) }
        FormPage {
            GroupedSection(header: "Age") {
                FormPickerRow(title: "Youngest", selection: $app.matchPreferences.minAge,
                              options: Array(MatchPreferences.ages.lowerBound...chosen.maxAge), label: { "\($0)" })
                FormPickerRow(title: "Oldest", selection: $app.matchPreferences.maxAge,
                              options: Array(chosen.minAge...MatchPreferences.ages.upperBound), label: { "\($0)" })
            }
            GroupedSection(header: "Community",
                           footer: "People who fit are marked in the feed and on their profile. You still see everyone, and anyone can still send you an interest.") {
                CheckRow(title: "Any", isOn: chosen.communities.isEmpty) { app.matchPreferences.communities = [] }
                ForEach(communities, id: \.self) { name in
                    CheckRow(title: name, isOn: chosen.communities.contains(name)) { app.matchPreferences.toggle(name) }
                }
            }
        }
        .pageHeader("Match preferences")
        .onChange(of: app.matchPreferences) { app.matchPreferencesChanged() }
    }
}
