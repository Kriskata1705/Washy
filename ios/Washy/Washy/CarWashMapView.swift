import CoreLocation
import MapKit
import SwiftUI

// A map of the car washes around a point, with a list sorted by distance.
// Tapping a car wash (on the map or in the list) shows a card with
// "Навигирай" (driving directions in Apple Maps) and "Обади се".
// Everything comes from Apple Maps: no backend involved. Links hand the user over
// to Google Maps for more places, reviews and photos (see CarWashGoogleMaps).
struct CarWashMapView: View {
    // Where to search first, and where distances are measured from
    // (normally the user's location; Sofia when we don't have it)
    let center: CLLocationCoordinate2D

    // The panel at the bottom is always in exactly one of these situations
    enum LoadState {
        case loading
        case loaded
        case failed
    }

    // What the map camera shows. A binding to it lets us move the map from code.
    @State private var position: MapCameraPosition
    @State private var carWashes: [CarWash] = []
    @State private var loadState: LoadState = .loading
    // The id of the tapped car wash; nil = nothing selected.
    // The map writes into it when a marker is tapped, the list does the same.
    @State private var selectedID: String?
    // Where the last search looked, and the centre of what the map shows now.
    // When they are far apart, we offer "Търси в тази зона".
    @State private var searchedCenter: CLLocationCoordinate2D
    @State private var visibleCenter: CLLocationCoordinate2D?
    // How far the camera is from the ground (metres) = the zoom level the user chose
    @State private var cameraDistance: CLLocationDistance = 8_000
    // Bumped by one to start a new search (see .task(id:) below)
    @State private var searchNumber = 0
    // The car wash whose Apple Maps place card is open; nil = closed
    @State private var placeCardItem: MKMapItem?
    // Height of the screen area, so the list never covers more than ~40% of the map
    @State private var availableHeight: CGFloat = 600

    @Environment(\.openURL) private var openURL

    private let search = CarWashSearch()

    // A custom init, because @State properties that depend on "center" must be
    // given their first value here ("_position" is the State wrapper itself).
    init(center: CLLocationCoordinate2D) {
        self.center = center
        _position = State(initialValue: .region(MKCoordinateRegion(
            center: center, latitudinalMeters: 8_000, longitudinalMeters: 8_000)))
        _searchedCenter = State(initialValue: center)
    }

    // The tapped car wash, found by its id. ".first { }" = Python's next(...)
    private var selected: CarWash? {
        carWashes.first { $0.id == selectedID }
    }

    // True when the map has been moved more than 5 km away from the searched spot
    private var movedFarAway: Bool {
        guard let visibleCenter else { return false }
        return distance(visibleCenter, searchedCenter) > CarWashSearch.radius / 2
    }

    var body: some View {
        Map(position: $position, selection: $selectedID) {
            UserAnnotation()   // the blue dot (only if the app may use the location)
            ForEach(carWashes) { wash in
                Marker(wash.name, systemImage: "bubbles.and.sparkles.fill", coordinate: wash.coordinate)
                    .tint(.blue)
                    .tag(wash.id)   // the value written into selectedID when tapped
            }
        }
        // Hide Apple's own shops and cafés, and use the "muted" (paler) map colours,
        // so our car wash markers stand out (Apple's HIG suggests muted for maps
        // that carry a lot of their own content)
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        // Runs when the user stops moving the map
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleCenter = context.region.center
            cameraDistance = context.camera.distance
        }
        // Whenever something gets selected (marker or list row), bring it to the
        // middle of the visible map so the card never hides it
        .onChange(of: selectedID) {
            if let selected { focus(on: selected) }
        }
        .overlay(alignment: .top) {
            if movedFarAway && loadState != .loading {
                Button("Търси в тази зона", systemImage: "magnifyingglass") {
                    if let visibleCenter { startSearch(around: visibleCenter) }
                }
                .buttonStyle(.glass)   // iOS 26 "Liquid Glass" floating button
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // The bottom panel; the map's controls and Apple's logo move up above it
        .safeAreaInset(edge: .bottom) {
            bottomPanel
                .padding(.horizontal)
                .padding(.bottom, 8)
        }
        .animation(.default, value: movedFarAway)
        .animation(.default, value: selectedID)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            availableHeight = height
        }
        // Apple's own place card (opening hours, photos, rating, website).
        // The app itself can't read the opening hours, but Apple's card can show them.
        .mapItemDetailSheet(item: $placeCardItem)
        .navigationTitle("Автомивки наблизо")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // A "more" menu (⋯) instead of a lone icon: an arrow icon on its own
                // wouldn't tell people it opens Google Maps (Apple: "Don't make people
                // guess" what a toolbar item does). Inside the menu the full text shows.
                Menu("Още", systemImage: "ellipsis") {
                    Button("Търси в Google Maps", systemImage: "arrow.up.forward.app",
                           action: searchInGoogleMaps)
                        .accessibilityHint("Отваря Google Maps с автомивките в тази зона")
                }
            }
        }
        // Runs on appear and again whenever searchNumber changes.
        // A search still running is cancelled automatically.
        .task(id: searchNumber) {
            await runSearch()
        }
    }

    // MARK: - Bottom panel

    @ViewBuilder
    private var bottomPanel: some View {
        if let selected {
            let card = CarWashCard(
                wash: selected,
                onNavigate: { navigate(to: selected) },
                onCall: { call(selected) },
                onShowDetails: { placeCardItem = selected.mapItem },
                onClose: { selectedID = nil }
            )
            // With the largest text sizes the card can get taller than half the
            // screen; then it scrolls instead of pushing the map away
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
            }
            .frame(maxHeight: availableHeight * 0.55)
            .panelBackground()
        } else {
            resultsPanel
                .panelBackground()
        }
    }

    @ViewBuilder
    private var resultsPanel: some View {
        switch loadState {
        case .loading:
            HStack(spacing: 12) {
                ProgressView()
                Text("Търсим автомивки…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding()
        case .failed:
            VStack(spacing: 12) {
                Label("Не успяхме да потърсим автомивки. Провери интернет връзката.",
                      systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.secondary)
                Button("Опитай пак") { startSearch(around: searchedCenter) }
                    .buttonStyle(.bordered)
                googleMapsSearchButton
            }
            .frame(maxWidth: .infinity)
            .padding()
        case .loaded where carWashes.isEmpty:
            VStack(spacing: 6) {
                Label("Няма намерени автомивки наблизо", systemImage: "mappin.slash")
                    .font(.headline)
                Text("Премести картата и натисни „Търси в тази зона“.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                // Google Maps often knows places that Apple Maps doesn't
                googleMapsSearchButton
                    .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding()
        case .loaded:
            VStack(alignment: .leading, spacing: 0) {
                Text(countText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding([.horizontal, .top])
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                // ViewThatFits uses the plain list when it is short enough,
                // and the scrolling one when it would be too tall
                ViewThatFits(in: .vertical) {
                    rows
                    ScrollView { rows }
                }
                .frame(maxHeight: availableHeight * 0.4)
            }
        }
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(carWashes) { wash in
                Button {
                    select(wash)
                } label: {
                    CarWashRow(wash: wash)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Показва автомивката на картата")
                if wash.id != carWashes.last?.id {
                    Divider().padding(.leading)
                }
            }
        }
    }

    // Used in the empty and error states: a plain text button, so it stays
    // quieter than the main action ("Опитай пак") next to it
    private var googleMapsSearchButton: some View {
        Button("Търси в Google Maps", systemImage: "arrow.up.forward.app",
               action: searchInGoogleMaps)
            .font(.subheadline)
            .accessibilityHint("Отваря Google Maps с автомивките в тази зона")
    }

    // "1 автомивка до 10 км" / "38 автомивки до 10 км"
    private var countText: String {
        let km = String(Int(CarWashSearch.radius / 1_000))   // a String, so only the count is plural
        // plural forms ("1 автомивка" / "38 автомивки" / "1 car wash") are in the catalog
        return String(localized: "\(carWashes.count) автомивки до \(km) км")
    }

    // MARK: - Actions

    private func startSearch(around coordinate: CLLocationCoordinate2D) {
        searchedCenter = coordinate
        selectedID = nil
        searchNumber += 1   // .task(id:) notices the change and runs runSearch()
    }

    private func runSearch() async {
        loadState = .loading
        do {
            carWashes = try await search.search(around: searchedCenter, measuringFrom: center)
            loadState = .loaded
        } catch is CancellationError {
            // A newer search replaced this one: leave the state to it
        } catch {
            if Task.isCancelled { return }   // same, reported as a different error
            loadState = .failed
        }
    }

    private func select(_ wash: CarWash) {
        selectedID = wash.id   // .onChange(of: selectedID) above moves the map
    }

    // Moves the map to the car wash. Keeps the user's zoom if they are already
    // close in; zooms in to about street level (4 km) if they are far out.
    private func focus(on wash: CarWash) {
        withAnimation {
            position = .camera(MapCamera(centerCoordinate: wash.coordinate,
                                         distance: min(cameraDistance, 4_000)))
        }
    }

    // Opens Apple Maps with driving directions from the current location
    private func navigate(to wash: CarWash) {
        wash.mapItem.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
        ])
    }

    private func call(_ wash: CarWash) {
        guard let url = phoneURL(for: wash) else { return }
        openURL(url)   // iOS asks "Call +359 …?" before dialling
    }

    // Opens Google Maps (app or website) searching for car washes around the
    // centre of what the map shows now
    private func searchInGoogleMaps() {
        let point = visibleCenter ?? searchedCenter
        guard let url = CarWashGoogleMaps.nearbySearchURL(around: point) else { return }
        openURL(url)
    }

    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

// "+359 88 612 3436" -> tel:+359886123436 (a phone link without spaces)
private func phoneURL(for wash: CarWash) -> URL? {
    guard let number = wash.phoneNumber else { return nil }
    // Keep only digits and "+", like "".join(c for c in s if c.isdigit() or c == "+")
    let digits = number.filter { $0.isNumber || $0 == "+" }
    return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
}

// MARK: - Pieces

// One line of the list: name, address, and the distance on the right
private struct CarWashRow: View {
    let wash: CarWash
    // The text size chosen in Settings (Dynamic Type)
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // With the very large "accessibility" text sizes there is no room for the
        // distance on the right, so it goes under the name instead.
        // AnyLayout lets us switch between HStack and VStack like a variable.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            if !typeSize.isAccessibilitySize {   // no room for the icon at huge sizes
                Image(systemName: "bubbles.and.sparkles.fill")
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)   // decoration only
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(wash.name)
                    .font(.body.weight(.medium))
                if let address = wash.address {
                    Text(address)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                CarWashTags(wash: wash)
            }
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            Text(wash.distanceText)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .contentShape(.rect)   // the whole row is tappable, not only the text
        // VoiceOver reads the row as one sentence instead of four separate pieces
        .accessibilityElement(children: .combine)
    }
}

// The card shown for the tapped car wash
private struct CarWashCard: View {
    let wash: CarWash
    let onNavigate: () -> Void
    let onCall: () -> Void
    let onShowDetails: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(wash.name)
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    // "1,2 км · бул. Витоша 1"
                    Text([wash.distanceText, wash.address].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    CarWashTags(wash: wash)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        // Apple's minimum comfortable tap area is 44 × 44 points
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Затвори")
            }

            // Side by side normally; stacked when the text is very large
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack { buttons }
            }

            // Two quieter text links under the main buttons. Side by side when
            // they fit, otherwise one under the other (large text sizes).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { links }
                VStack(alignment: .leading, spacing: 10) { links }
            }
            .font(.subheadline)
        }
        .padding()
    }

    @ViewBuilder
    private var links: some View {
        // Opening hours, photos and reviews, straight from Apple Maps
        Button("Работно време и още", systemImage: "info.circle", action: onShowDetails)
        // The same place in Google Maps, which usually has more reviews and photos.
        // A Link opens its URL through SwiftUI's openURL: the Google Maps app if
        // it is installed, otherwise Safari.
        if let url = wash.googleMapsURL {
            Link(destination: url) {
                Label("Виж в Google Maps", systemImage: "arrow.up.forward.app")
            }
            .accessibilityHint("Отваря мястото в Google Maps с отзиви и снимки")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: onNavigate) {
            Label("Навигирай", systemImage: "car.fill")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityHint("Отваря Apple Maps с маршрут с кола")

        if phoneURL(for: wash) != nil {
            Button(action: onCall) {
                Label("Обади се", systemImage: "phone.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityHint(wash.phoneNumber ?? "")
        }
    }
}

// Small "24/7" and "Самообслужване" labels. Both come from the place's own name,
// because Apple Maps doesn't give apps the opening hours.
private struct CarWashTags: View {
    let wash: CarWash

    var body: some View {
        if wash.isOpen24h || wash.isSelfService {
            HStack(spacing: 10) {
                if wash.isOpen24h {
                    Label("24/7", systemImage: "moon.stars.fill")
                        .accessibilityLabel("Денонощно")   // VoiceOver would read "24 slash 7"
                }
                if wash.isSelfService {
                    Label("Самообслужване", systemImage: "hand.raised.fill")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private extension View {
    // The rounded, slightly see-through background of the bottom panel.
    // A material (frosted glass) adapts to light and dark mode by itself.
    func panelBackground() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: .rect(cornerRadius: 24))
    }
}

#Preview {
    NavigationStack {
        CarWashMapView(center: LocationService.sofia)
    }
}
