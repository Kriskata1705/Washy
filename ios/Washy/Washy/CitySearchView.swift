import CoreLocation
import MapKit
import Observation
import SwiftUI

// The "choose a place" sheet: "Моето местоположение", the starred places,
// and a search field for any town or village in Bulgaria.
// Shown as a sheet by the home screen: .sheet { CitySearchView(model: model) }
struct CitySearchView: View {
    let model: ForecastViewModel  // @Observable: reading it here makes the view follow its changes

    // The user's washing hours (same settings as ContentView), needed to reload
    @AppStorage(SettingsKey.includeNight) private var includeNight = SettingsDefault.includeNight
    @AppStorage(SettingsKey.washStartHour) private var washStartHour = SettingsDefault.washStartHour
    @AppStorage(SettingsKey.washEndHour) private var washEndHour = SettingsDefault.washEndHour
    @Environment(\.dismiss) private var dismiss  // closes the sheet

    // @State = data owned by this view; SwiftUI keeps it while the sheet is open
    @State private var completer = CitySearchCompleter()
    @State private var isResolving = false            // looking up a tapped result
    @State private var problem: String?               // polite message, e.g. "outside Bulgaria"
    @State private var renaming: SavedPlace?          // favourite whose label is being edited
    @State private var newLabel = ""

    var body: some View {
        NavigationStack {
            List {
                if completer.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    placesSections
                } else {
                    resultsSection
                }
            }
            .navigationTitle("Място")
            .navigationBarTitleDisplayMode(.inline)
            // The search field. "displayMode: .always" keeps it visible while scrolling.
            .searchable(text: $completer.query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Град или село в България")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // iOS 26 "close" button: the standard ✕ for sheets
                    Button(role: .close) { dismiss() }
                }
                if !model.favourites.isEmpty && completer.query.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        EditButton()  // turns on drag-to-reorder and delete buttons
                    }
                }
            }
            .overlay {
                if isResolving {
                    ProgressView()
                        .controlSize(.large)
                        .padding(24)
                        .background(.regularMaterial, in: .rect(cornerRadius: 16))
                        .accessibilityLabel("Търсим мястото")
                }
            }
            // A new search hides the old "outside Bulgaria" message
            .onChange(of: completer.query) { problem = nil }
            // A light tap in the hand when a place is starred
            .sensoryFeedback(.success, trigger: model.favourites.count) { old, new in new > old }
            .alert("Име на мястото",
                   isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(renaming?.name ?? "", text: $newLabel)
                Button("Запази") {
                    if let renaming { model.renameFavourite(renaming, to: newLabel) }
                }
                Button("Отказ", role: .cancel) {}
            } message: {
                Text("Напр. „Вкъщи“ или „Вилата“. Остави празно за името на града.")
            }
        }
    }

    // MARK: - Sections

    // Shown when the search field is empty
    @ViewBuilder
    private var placesSections: some View {
        Section {
            Button {
                choose(nil)
            } label: {
                CityRow(title: String(localized: "Моето местоположение"),
                        subtitle: String(localized: "Според GPS на телефона"),
                        systemImage: "location.fill",
                        isSelected: model.selectedPlace == nil)
            }
        }

        Section {
            if model.favourites.isEmpty {
                // An empty state that explains how to fill the list
                Label("Потърси град и докосни звездата, за да го запазиш тук.",
                      systemImage: "star")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.favourites) { place in
                Button {
                    choose(place)
                } label: {
                    CityRow(title: place.displayName,
                            subtitle: place.label == nil ? nil : place.name,
                            systemImage: "mappin.circle.fill",
                            isSelected: model.selectedPlace?.id == place.id)
                }
                .swipeActions(edge: .leading) {
                    Button("Преименувай", systemImage: "pencil") { startRenaming(place) }
                        .tint(.blue)
                }
                .contextMenu {
                    Button("Преименувай", systemImage: "pencil") { startRenaming(place) }
                    Button("Премахни от любими", systemImage: "star.slash", role: .destructive) {
                        model.removeFavourite(place)
                    }
                }
                // VoiceOver users can't swipe easily: offer the same actions in the rotor
                .accessibilityAction(named: "Преименувай") { startRenaming(place) }
            }
            .onDelete { model.removeFavourites(at: $0) }   // swipe left to delete
            .onMove { model.moveFavourites(from: $0, to: $1) }  // drag in edit mode
        } header: {
            Text("Любими")
        }
    }

    // Shown while typing
    @ViewBuilder
    private var resultsSection: some View {
        // The problem is shown in the list, not in an alert: Apple advises against
        // alerts that only inform (HIG, Alerts)
        if let problem {
            Section {
                // Orange only on the icon: orange text is hard to read on a light background
                Label {
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.subheadline)
            }
        }
        Section {
            if completer.results.isEmpty {
                if completer.failed {
                    Label("Търсенето не работи в момента. Провери връзката.", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                } else {
                    // The built-in "nothing found" screen
                    ContentUnavailableView.search(text: completer.query)
                }
            }
            ForEach(completer.results, id: \.self) { completion in
                HStack {
                    Button {
                        Task { await pick(completion, addToFavourites: false) }
                    } label: {
                        CityRow(title: completion.title,
                                subtitle: completion.subtitle.isEmpty ? nil : completion.subtitle,
                                systemImage: "mappin.and.ellipse",
                                isSelected: false)
                    }
                    // Two buttons in one row: without .borderless the whole row
                    // would act as one button
                    .buttonStyle(.borderless)
                    .tint(.primary)

                    Button {
                        Task { await pick(completion, addToFavourites: true) }
                    } label: {
                        Image(systemName: "star")
                            .font(.title3)
                            .frame(minWidth: 44, minHeight: 44)  // Apple's minimum tap size
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Добави \(completion.title) в любими")
                }
            }
        }
    }

    // MARK: - Actions

    // Selects a place (nil = GPS), closes the sheet and reloads the forecast.
    // The reload runs in its own Task, so closing the sheet does not cancel it.
    private func choose(_ place: SavedPlace?) {
        let hours = WashHours(includeNight: includeNight, startHour: washStartHour, endHour: washEndHour)
        Task { await model.select(place, hours: hours) }
        dismiss()
    }

    private func startRenaming(_ place: SavedPlace) {
        newLabel = place.label ?? ""
        renaming = place
    }

    // A search suggestion was tapped: find its coordinates, check it's in Bulgaria,
    // then either select it or star it.
    private func pick(_ completion: MKLocalSearchCompletion, addToFavourites: Bool) async {
        guard !isResolving else { return }
        isResolving = true
        defer { isResolving = false }  // runs when the function ends, like "finally"

        guard let place = await CitySearchCompleter.resolve(completion) else {
            problem = String(localized: "Не намерихме „\(completion.title)“. Провери връзката и опитай пак.")
            return
        }
        guard LocationService.isInBulgaria(place.coordinate) else {
            problem = String(localized: "„\(place.name)“ е извън България. Washy засега работи само за места в България.")
            return
        }

        if addToFavourites {
            model.addFavourite(place)
            completer.query = ""  // back to the list, where the new favourite now shows
        } else {
            // Already starred? Select the favourite itself, so its label and checkmark show
            let favourite = model.favourites.first { $0.isSameSpot(as: place) }
            choose(favourite ?? place)
        }
    }
}

// One row: icon, name, optional second line, checkmark when it's the current place
private struct CityRow: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)  // decoration only
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)  // the whole row is tappable, not only the text
        // VoiceOver reads the row as one item: "Варна, избрано"
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// Wraps Apple's MKLocalSearchCompleter, the engine behind the suggestions in Apple Maps.
// It gives suggestions while typing ("Вар" -> "Варна, България"); they have no
// coordinates yet, so resolve() looks the chosen one up with MKLocalSearch.
// It is a class (not a struct) because MapKit calls us back through a "delegate"
// object, an older callback style: like passing an object with on_result() methods.
@Observable
final class CitySearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    // What's typed in the search field; every change asks MapKit for new suggestions
    var query = "" {
        didSet { completer.queryFragment = query }
    }
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var failed = false

    // @ObservationIgnored: not screen data, SwiftUI doesn't need to watch it
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    // A box around Bulgaria: suggestions from here come first
    static let bulgariaRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 42.75, longitude: 25.4),
        span: MKCoordinateSpan(latitudeDelta: 3.4, longitudeDelta: 6.8))

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address  // places, not shops or restaurants
        // Only towns, villages and areas, not street addresses
        completer.addressFilter = MKAddressFilter(including: [
            .locality, .subLocality, .administrativeArea, .subAdministrativeArea,
        ])
        completer.region = Self.bulgariaRegion
    }

    // MapKit calls these on the main thread when suggestions arrive or fail
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        failed = false
        // Bulgarian places first (e.g. "Банско, България" before "Банско, Северна Македония").
        // sorted(by:) keeps it simple; Python: sorted(results, key=lambda r: not is_bg(r))
        results = completer.results.enumerated()
            .sorted { lhs, rhs in
                let left = Self.looksBulgarian(lhs.element), right = Self.looksBulgarian(rhs.element)
                return left == right ? lhs.offset < rhs.offset : left
            }
            .map(\.element)
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
        // An empty or very short query also "fails"; only call it a problem when typed
        failed = !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func looksBulgarian(_ completion: MKLocalSearchCompletion) -> Bool {
        let text = completion.subtitle.lowercased()
        return text.contains("bulgaria") || text.contains("българия")
    }

    // Turns a suggestion into a place with coordinates; nil if not found (or offline).
    static func resolve(_ completion: MKLocalSearchCompletion) async -> SavedPlace? {
        let request = MKLocalSearch.Request(completion: completion)
        request.resultTypes = .address
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            return nil
        }
        let coordinate = item.location.coordinate
        let name = await bulgarianName(for: item) ?? item.name ?? completion.title
        return SavedPlace(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    // On a phone set to English MapKit answers "Veliko Tarnovo"; we want "Велико Търново".
    // A test on a Mac (December 2026): the search result's own name is often already in
    // Cyrillic, otherwise asking for the town at that spot in Bulgarian usually works.
    private static func bulgarianName(for item: MKMapItem) async -> String? {
        if let name = item.name, isCyrillic(name) { return name }
        guard let request = MKReverseGeocodingRequest(location: item.location) else { return nil }
        request.preferredLocale = Locale(identifier: "bg_BG")
        let city = try? await request.mapItems.first?.addressRepresentations?.cityName
        if let city, isCyrillic(city) { return city }
        return nil
    }

    private static func isCyrillic(_ text: String) -> Bool {
        // Cyrillic letters live in Unicode block U+0400...U+04FF
        text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }
}

#Preview("Без любими") {
    CitySearchView(model: ForecastViewModel())
}

#Preview("Тъмен режим") {
    CitySearchView(model: ForecastViewModel())
        .preferredColorScheme(.dark)
}
