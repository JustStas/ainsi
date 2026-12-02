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
    @Published var venues: [Venue] = []
    @Published var message: String?
    @Published var status = "Определяем местоположение…"

    private let location = CLLocationManager()
    private var search: MKLocalSearch?
    private var timeout: Task<Void, Never>?
    private var waitingForConsent = false
    private var polling = false

    func start() {
        stop()
        message = nil
        venues = []
        status = "Определяем местоположение…"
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
                self.message = "Поиск затянулся. Попробуйте ещё раз или укажите название и город вручную."
            }
        default:
            message = "Разрешите геолокацию в настройках iPhone или укажите название и город вручную."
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
        guard waitingForConsent, manager.authorizationStatus != .notDetermined else { return }
        start()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard polling else { return }
        stop()
        message = "Не удалось получить геопозицию. Можно выбрать ресторан вручную."
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard polling, let origin = locations.last else { return }
        polling = false
        status = "Ищем рестораны и кафе…"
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
                if venues.isEmpty { message = "Поблизости ничего не найдено. Укажите ресторан вручную." }
            } catch {
                guard search === lookup else { return }
                message = "Карты Apple не вернули результаты. Попробуйте ещё раз или укажите ресторан вручную."
            }
            stop()
        }
    }
}

struct Nearby: View {
    var select: (Venue) -> Void
    @StateObject private var search = PlaceSearch()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let message = search.message {
                    VStack(spacing: 16) {
                        Image(systemName: "mappin.slash").font(.title).foregroundStyle(Theme.accent)
                        Text(message).multilineTextAlignment(.center)
                        Button("Повторить", action: search.start)
                            .buttonStyle(.bordered).accessibilityIdentifier("nearby.retry")
                    }.padding(32)
                } else if search.venues.isEmpty {
                    ProgressView(search.status)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            Text("Выберите место, чтобы поискать его меню.")
                                .font(.subheadline).foregroundStyle(Theme.muted)
                            ForEach(search.venues) { venue in
                                Button {
                                    select(venue)
                                    dismiss()
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(venue.name).font(.headline)
                                            Text(venue.address).font(.caption).foregroundStyle(Theme.muted)
                                        }.multilineTextAlignment(.leading)
                                        Spacer()
                                        Text("\(Int(venue.distance.rounded())) м")
                                            .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.accent)
                                    }.panel()
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("nearby.pick")
                            }
                        }.padding()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .foregroundStyle(Theme.ink)
            .navigationTitle("Рестораны рядом")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .onAppear(perform: search.start)
            .onDisappear(perform: search.stop)
        }.tint(Theme.accent)
    }
}
