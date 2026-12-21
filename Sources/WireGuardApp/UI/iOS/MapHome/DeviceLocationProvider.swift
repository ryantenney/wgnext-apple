// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import CoreLocation

/// One-shot CoreLocation fix for the Map Home screen, reverse-geocoded into an
/// `EndpointLocation` so the map can label it like any other place.
///
/// Only used when the user opts in to `UserLocationMode.deviceLocation`; the
/// default time-zone approximation never touches CoreLocation. Requests
/// "when in use" authorization on first use and reports a typed failure when
/// it is refused, so callers can offer Settings.
final class DeviceLocationProvider: NSObject {

    enum Failure: Error {
        /// The user declined, or location services are off system-wide.
        case notAuthorized
        /// Authorized, but no usable fix arrived.
        case unavailable
    }

    /// Shared instance; a fix in flight is reused rather than started twice.
    static let shared = DeviceLocationProvider()

    /// How long to wait for a place name before settling for coordinates.
    private static let geocodeTimeout: TimeInterval = 4

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var pendingCompletions = [(Result<EndpointLocation, Failure>) -> Void]()

    /// True when the user has already granted access, so callers can decide
    /// whether choosing this mode will show a system prompt.
    var isAuthorized: Bool {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: return true
        default: return false
        }
    }

    /// True when the user has actively refused; re-asking does nothing and the
    /// UI should point at Settings instead.
    var isDenied: Bool {
        switch manager.authorizationStatus {
        case .denied, .restricted: return true
        default: return false
        }
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    /// Requests a single fix, asking for authorization first if needed.
    /// The completion always runs on the main queue.
    func requestLocation(completion: @escaping (Result<EndpointLocation, Failure>) -> Void) {
        assert(Thread.isMainThread)
        pendingCompletions.append(completion)
        guard pendingCompletions.count == 1 else { return }

        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            finish(.failure(.notAuthorized))
        }
    }

    private func finish(_ result: Result<EndpointLocation, Failure>) {
        let completions = pendingCompletions
        pendingCompletions.removeAll()
        DispatchQueue.main.async {
            completions.forEach { $0(result) }
        }
    }

    /// Turns a fix into a labelled location. Reverse geocoding needs the
    /// network and can be slow, rate-limited, or unavailable, so it is
    /// best-effort and time-boxed: the coordinates alone already place the dot
    /// correctly, and a missing label degrades to "48.86°N, 2.35°E".
    private func resolve(_ location: CLLocation) {
        let coordinate = location.coordinate
        // Both callers below run on the main queue, so this needs no lock.
        var hasCompleted = false
        let complete: (CLPlacemark?) -> Void = { [weak self] placemark in
            guard !hasCompleted else { return }
            hasCompleted = true
            self?.finish(.success(EndpointLocation(placemark: placemark, coordinate: coordinate)))
        }

        // Strict privacy: no place-name lookup, which would send the
        // coordinates to Apple. Callers don't reach here under strict privacy
        // today; this keeps it that way if one ever does.
        guard !PrivacySettings.isStrict else {
            complete(nil)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + DeviceLocationProvider.geocodeTimeout) {
            complete(nil)
        }
        geocoder.reverseGeocodeLocation(location) { placemarks, _ in
            DispatchQueue.main.async { complete(placemarks?.first) }
        }
    }
}

extension DeviceLocationProvider: CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !pendingCompletions.isEmpty else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .notDetermined:
            break
        default:
            finish(.failure(.notAuthorized))
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !pendingCompletions.isEmpty else { return }
        guard let location = locations.last else {
            finish(.failure(.unavailable))
            return
        }
        resolve(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard !pendingCompletions.isEmpty else { return }
        finish(.failure(.unavailable))
    }
}

extension EndpointLocation {
    /// Builds a location from a reverse-geocoded placemark, falling back to the
    /// raw coordinates when the geocoder has nothing (offline, or open water).
    init(placemark: CLPlacemark?, coordinate: CLLocationCoordinate2D) {
        let city = placemark?.locality ?? placemark?.subAdministrativeArea ?? placemark?.administrativeArea ?? ""
        let country = placemark?.country ?? ""
        let countryCode = placemark?.isoCountryCode ?? ""
        let name = city.isEmpty && country.isEmpty
            ? EndpointLocation.coordinateLabel(latitude: coordinate.latitude, longitude: coordinate.longitude)
            : city
        self.init(city: name,
                  country: country,
                  countryCode: countryCode,
                  latitude: coordinate.latitude,
                  longitude: coordinate.longitude)
    }
}
