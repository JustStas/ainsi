import SwiftUI
import CoreLocation
import MapKit

struct Venue: Identifiable {
    let id = UUID()
    let name: String
    let city: String
    let country: String
    let website: String
    let address: String
    let distance: CLLocationDistance

    static func matches(_ venues: [Venue], query: String) -> [Venue] {
        let terms = normalized(query).split(separator: " ")
        guard !terms.isEmpty else { return venues }
        return venues.filter { venue in
            let text = normalized(venue.name + " " + venue.address)
            return terms.allSatisfy { text.contains($0) }
        }
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB"))
            .filter { $0 != "'" && $0 != "’" }
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }
}

extension Venue {
    init?(item: MKMapItem, origin: CLLocation) {
        guard let name = item.name, !name.isEmpty, let point = item.placemark.location else { return nil }
        let mark = item.placemark
        self.name = name
        distance = origin.distance(from: point)
        city = mark.locality ?? mark.subAdministrativeArea ?? ""
        country = mark.isoCountryCode ?? ""
        website = item.url?.absoluteString ?? ""
        address = [mark.thoroughfare, mark.subThoroughfare, mark.locality].compactMap { $0 }.joined(separator: " ")
    }
}

@MainActor
private final class PlaceSearch: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    enum Recovery { case retry, settings, manual }
    @Published var recovery = Recovery.retry
    @Published var approximate = false
    @Published var venues: [Venue] = []
    @Published var message: String?
    @Published var status = "Finding your location…"

    private let location = CLLocationManager()
    private var search: MKLocalSearch?
    private var timeout: Task<Void, Never>?
    private var waitingForConsent = false
    private var polling = false

    func start() {
        stop()
        message = nil
        recovery = .retry
        #if DEBUG && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "testNearbyList") {
            venues = [
                Venue(name: "Bakery", city: "London", country: "GB", website: "", address: "West Street", distance: 35),
                Venue(name: "Riverside Café", city: "London", country: "GB", website: "", address: "East Street", distance: 90)
            ]
            return
        }
        #endif
        venues = []
        status = "Finding your location…"
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        switch location.authorizationStatus {
        case .notDetermined:
            waitingForConsent = true
            location.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            polling = true
            location.requestLocation()
            timeout = Task {
                try? await Task.sleep(for: .seconds(35))
                guard !Task.isCancelled else { return }
                self.stop()
                self.message = "The search timed out. Try again or enter the restaurant name and city manually."
            }
        case .denied:
            recovery = .settings
            message = "Location access is off."
        default:
            recovery = .manual
            message = "Location access is restricted."
        }
    }

    func stop() {
        polling = false
        waitingForConsent = false
        location.stopUpdatingLocation()
        timeout?.cancel()
        timeout = nil
        search?.cancel()
        search = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined,
              waitingForConsent || (recovery == .settings && manager.authorizationStatus != .denied) else { return }
        start()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard polling else { return }
        stop()
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            start()
        } else {
            recovery = (error as? CLError)?.code == .network ? .retry : .manual
            message = "Couldn’t find your location."
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard polling, let origin = locations.last else { return }
        polling = false
        approximate = manager.accuracyAuthorization == .reducedAccuracy || origin.horizontalAccuracy > 100
        status = "Searching for restaurants and cafés…"
        let request = MKLocalPointsOfInterestRequest(center: origin.coordinate, radius: 1500)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.restaurant, .cafe, .bakery, .brewery])
        let lookup = MKLocalSearch(request: request)
        search = lookup
        Task {
            do {
                let result = try await lookup.start()
                guard search === lookup else { return }
                venues = result.mapItems.compactMap { Venue(item: $0, origin: origin) }
                    .sorted { $0.distance < $1.distance }
                if venues.isEmpty { recovery = .manual; message = "No places found nearby." }
            } catch {
                guard search === lookup else { return }
                if (error as? MKError)?.code == .placemarkNotFound { recovery = .manual }
                message = "Apple Maps couldn’t find nearby places."
            }
            stop()
        }
    }
}

struct Nearby: View {
    @Environment(\.ainsiTheme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    var enterManually: () -> Void
    var select: (Venue) -> Void
    @Environment(\.openURL) private var openURL
    @StateObject private var search = PlaceSearch()
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let message = search.message {
                    ScrollView {
                        VStack(spacing: 16) {
                            Image(systemName: "mappin.slash").font(.title).foregroundStyle(theme.accent)
                            Text(message).multilineTextAlignment(.center)
                            Button("Enter manually") { enterManually(); dismiss() }
                                .ainsiActionStyle(prominent: true).accessibilityIdentifier("nearby.manual")
                            if search.recovery == .retry {
                                Button("Try again", action: search.start)
                                    .ainsiActionStyle().accessibilityIdentifier("nearby.retry")
                            } else if search.recovery == .settings {
                                Button("Open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                                }.ainsiActionStyle().accessibilityIdentifier("nearby.settings")
                            }
                        }.frame(maxWidth: .infinity).padding(.vertical, MainTabLayout.gap)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else if search.venues.isEmpty {
                    ProgressView(search.status)
                } else {
                    let matches = Venue.matches(search.venues, query: query)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(matches) { venue in
                                Button {
                                    select(venue)
                                    dismiss()
                                } label: {
                                    let layout = typeSize.isAccessibilitySize
                                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                                    layout {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(venue.name).font(.headline)
                                            Text(venue.address).font(.caption).foregroundStyle(theme.muted)
                                        }.multilineTextAlignment(.leading)
                                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                                        Text(search.approximate ? "Nearby" : "\(Int(venue.distance.rounded())) m").fixedSize()
                                            .font(.subheadline.monospacedDigit()).foregroundStyle(theme.accent)
                                    }.panel()
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("nearby.pick")
                            }
                        }.padding(.vertical, MainTabLayout.top)
                    }
                    .overlay {
                        if matches.isEmpty {
                            ContentUnavailableView("No matching restaurants", systemImage: "magnifyingglass",
                                                   description: Text("Try another name or address."))
                        }
                    }
                    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                                prompt: "Name or address")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .mainTabPage()
            .navigationTitle("Nearby restaurants")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .onAppear(perform: search.start)
            .onDisappear(perform: search.stop)
        }.tint(theme.accent)
    }
}
