// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Resolves the user's location for the Map Home landing page, per
/// `UserLocationMode`:
///
/// - `.timeZone` (default): the device time zone's representative coordinates
///   from the tz database. No system location permission, no network call.
/// - `.deviceLocation`: the last CoreLocation fix, refreshed by
///   `refreshDeviceLocationIfNeeded()` when the map appears.
/// - `.manual`: a city or dropped pin the user chose.
enum UserLocationProvider {

    struct ApproximateLocation {
        let latitude: Double
        let longitude: Double
        let label: String
        /// True when the position came from the user or the device rather than
        /// being inferred from the time zone; the map drops the "approximate"
        /// qualifier in that case.
        let isManualOverride: Bool
    }

    /// The mode in effect: strict privacy (`PrivacySettings`) turns device
    /// location into the time zone estimate without forgetting the choice.
    static var effectiveMode: UserLocationMode {
        let mode = EndpointLocationStore.userLocationMode
        return mode == .deviceLocation && PrivacySettings.isStrict ? .timeZone : mode
    }

    static func current() -> ApproximateLocation {
        switch effectiveMode {
        case .manual:
            if let override = EndpointLocationStore.userLocationOverride {
                return location(from: override)
            }
        case .deviceLocation:
            if let cached = EndpointLocationStore.cachedDeviceLocation {
                return location(from: cached)
            }
            // Authorized but no fix yet — fall through to the time zone so the
            // map still has somewhere to draw the user dot.
        case .timeZone:
            break
        }
        return timeZoneLocation()
    }

    /// Starts a one-shot CoreLocation fix when the user has opted into
    /// `.deviceLocation`. Cheap no-op in every other mode. `completion` runs on
    /// the main queue once the store has been updated (or immediately if there
    /// is nothing to do); observers of
    /// `EndpointLocationStore.locationsDidChangeNotification` also fire.
    static func refreshDeviceLocationIfNeeded(completion: (() -> Void)? = nil) {
        guard effectiveMode == .deviceLocation else {
            completion?()
            return
        }
        DeviceLocationProvider.shared.requestLocation { result in
            switch result {
            case .success(let location):
                EndpointLocationStore.cachedDeviceLocation = location
            case .failure(.notAuthorized):
                // Authorization was revoked in Settings; fall back to the time
                // zone rather than showing a stale fix indefinitely.
                EndpointLocationStore.cachedDeviceLocation = nil
                EndpointLocationStore.userLocationMode = .timeZone
            case .failure(.unavailable):
                break
            }
            completion?()
        }
    }

    /// Label for the current mode, for settings rows.
    static var modeDescription: String {
        switch effectiveMode {
        case .timeZone:
            return tr("mapHomeAutomaticTimeZone")
        case .deviceLocation:
            if let cached = EndpointLocationStore.cachedDeviceLocation {
                return tr(format: "mapHomeCurrentLocationValue (%@)", cached.flaggedDisplayName)
            }
            return tr("mapHomeUseCurrentLocation")
        case .manual:
            return EndpointLocationStore.userLocationOverride?.flaggedDisplayName ?? tr("mapHomeAutomaticTimeZone")
        }
    }

    private static func location(from endpoint: EndpointLocation) -> ApproximateLocation {
        return ApproximateLocation(latitude: endpoint.latitude,
                                   longitude: endpoint.longitude,
                                   label: endpoint.displayName,
                                   isManualOverride: true)
    }

    private static func timeZoneLocation() -> ApproximateLocation {
        let timeZone = TimeZone.current
        let coordinates = TimeZoneLocationTable.coordinates(for: timeZone)
        return ApproximateLocation(latitude: coordinates.latitude,
                                   longitude: coordinates.longitude,
                                   label: timeZoneCityName(from: timeZone.identifier),
                                   isManualOverride: false)
    }

    /// "America/Argentina/Buenos_Aires" → "Buenos Aires"
    private static func timeZoneCityName(from identifier: String) -> String {
        guard let cityComponent = identifier.split(separator: "/").last else { return identifier }
        return cityComponent.replacingOccurrences(of: "_", with: " ")
    }
}
