import MapKit
import SwiftUI

/// Finds towns with Apple Maps, which also knows their position and time zone.
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var failed = false
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        completer.addressFilter = MKAddressFilter(including: [.locality, .subLocality])
        // Sri Lankan towns first; others are found too.
        completer.region = MKCoordinateRegion(center: .init(latitude: 7.87, longitude: 80.77), span: .init(latitudeDelta: 5, longitudeDelta: 4))
    }

    func search(_ text: String) {
        failed = false
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            completer.cancel()
            results = []
        } else {
            completer.queryFragment = text
        }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        failed = false
        results = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        results = []
        failed = (error as? MKError)?.code != .placemarkNotFound
    }

    func place(for result: MKLocalSearchCompletion) async throws -> BirthPlace {
        guard let item = try? await MKLocalSearch(request: .init(completion: result)).start().mapItems.first,
              let zone = item.timeZone else { throw InputProblem(tr("Can't find this place. Try a larger town nearby.")) }
        let at = item.location.coordinate
        let name = [result.title, result.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
        return BirthPlace(name: String(name.prefix(100)), timezone: zone.identifier, latitude: at.latitude, longitude: at.longitude)
    }
}

/// The page to choose a birth place on.
struct BirthPlacePicker: View {
    let choose: (BirthPlace) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var search = PlaceSearch()
    @State private var text = ""
    @State private var opening = false
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List(search.results, id: \.self) { result in
                Button { open(result) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title).textStyle(theme.type.body).foregroundStyle(theme.colors.fg)
                        if !result.subtitle.isEmpty {
                            Text(result.subtitle).textStyle(theme.type.footnote).foregroundStyle(theme.colors.mut)
                        }
                    }
                }
                .listRowBackground(theme.colors.card)
            }
            .scrollContentBackground(.hidden)
            .background(theme.colors.bg.ignoresSafeArea())
            .overlay {
                if opening {
                    ProgressView()
                } else if search.failed {
                    ContentUnavailableView("Can't search", systemImage: "wifi.exclamationmark", description: Text("Check your connection."))
                } else if search.results.isEmpty {
                    ContentUnavailableView("Find your birth place", systemImage: "mappin.and.ellipse",
                                           description: Text("Type the town or city, or the nearest one you can find."))
                }
            }
            .disabled(opening)
            .searchable(text: $text, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town or city")
            .autocorrectionDisabled()
            .onChange(of: text) { search.search(text) }
            .onAppear { searching = true }
            .onChange(of: searching) { _, still in
                if !still { dismiss() } // the search's own close button closes the page too
            }
            .navigationTitle("Place of birth")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
        }
    }

    private func open(_ result: MKLocalSearchCompletion) {
        opening = true
        Task {
            do {
                choose(try await search.place(for: result))
                dismiss()
            } catch {
                app.showError(error)
            }
            opening = false
        }
    }
}

/// Birth time and place, for a real account. The app never fills them in by
/// itself: a wrong time gives a wrong chart.
struct BirthRows: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @State private var choosing = false

    var body: some View {
        @Bindable var app = app
        if app.horoscope.timeIsSet {
            FormDateRow(title: tr("Time of birth"), selection: $app.horoscope.timeOfBirth, mode: .time)
        } else {
            Button {
                app.horoscope.timeOfBirth = ClockTime.date(from: "12:00", on: .now) ?? .now
                app.horoscope.timeIsSet = true
            } label: {
                FormRow(title: tr("Time of birth"), value: tr("Add"), accessory: .chevron)
            }
            .buttonStyle(.plain)
        }
        Button { choosing = true } label: {
            FormRow(title: tr("Place of birth"), value: app.horoscope.birthPlace?.name ?? tr("Add"), accessory: .chevron)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $choosing) {
            BirthPlacePicker { app.horoscope.birthPlace = $0 }
                .sheetThemed(theme)
                .toastHost()
        }
        TextRow(title: tr("Name at birth"), text: $app.horoscope.nameAtBirth, prompt: tr("In English letters"))
            .autocorrectionDisabled()
    }
}
