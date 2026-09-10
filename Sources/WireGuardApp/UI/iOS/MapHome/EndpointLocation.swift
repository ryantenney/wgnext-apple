// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// A geographic location assigned to a tunnel's endpoint (or chosen by the
/// user as their own location) for display on the Map Home landing page.
struct EndpointLocation: Codable, Equatable {
    var city: String
    var country: String
    var countryCode: String
    var latitude: Double
    var longitude: Double

    init(city: MapCity) {
        self.city = city.name
        self.country = city.country
        self.countryCode = city.countryCode
        self.latitude = city.latitude
        self.longitude = city.longitude
    }

    init(city: String, country: String, countryCode: String, latitude: Double, longitude: Double) {
        self.city = city
        self.country = country
        self.countryCode = countryCode
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Fallback label for a pin that could not be reverse-geocoded (offline, or
    /// dropped mid-ocean): "48.86°N, 2.35°E".
    static func coordinateLabel(latitude: Double, longitude: Double) -> String {
        let latitudeText = String(format: "%.2f°%@", abs(latitude), latitude >= 0 ? "N" : "S")
        let longitudeText = String(format: "%.2f°%@", abs(longitude), longitude >= 0 ? "E" : "W")
        return "\(latitudeText), \(longitudeText)"
    }

    var displayName: String {
        return city.isEmpty ? country : city
    }

    var flagEmoji: String {
        return CountryFlag.emoji(forCountryCode: countryCode)
    }

    /// "🇩🇪 Frankfurt", or just "Frankfurt" when no flag is available.
    var flaggedDisplayName: String {
        let flag = flagEmoji
        return flag.isEmpty ? displayName : "\(flag) \(displayName)"
    }
}

enum CountryFlag {
    /// Flag emoji for an ISO 3166-1 alpha-2 country code, or an empty string
    /// when the code contains anything other than A-Z letters.
    static func emoji(forCountryCode code: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in code.uppercased().unicodeScalars where scalar.value >= 65 && scalar.value <= 90 {
            guard let regionalIndicator = Unicode.Scalar(0x1F1E6 + scalar.value - 65) else { continue }
            scalars.append(regionalIndicator)
        }
        return String(scalars)
    }
}

extension MapCity {
    var flagEmoji: String {
        return CountryFlag.emoji(forCountryCode: countryCode)
    }
}

/// How the Map Home screen resolves the user's own position.
enum UserLocationMode: String, Codable {
    /// Representative coordinates for the device time zone. The default: no
    /// location permission, no network call.
    case timeZone
    /// A one-shot CoreLocation fix, refreshed each time the map appears.
    /// Opt-in; requires "when in use" authorization.
    case deviceLocation
    /// A city or a pin the user chose by hand.
    case manual
}

/// Persists tunnel name → endpoint location assignments, plus the user's
/// location mode and manual override, in the shared app group defaults.
/// Follows the same pattern as RecentTunnelsTracker.
class EndpointLocationStore {

    static let locationsDidChangeNotification = Notification.Name("MapHomeEndpointLocationsDidChange")

    private static let keyTunnelLocations = "mapHomeTunnelEndpointLocations"
    private static let keyUserLocation = "mapHomeUserLocationOverride"
    private static let keyUserLocationMode = "mapHomeUserLocationMode"
    private static let keyDeviceLocation = "mapHomeDeviceLocationCache"

    private static var userDefaults: UserDefaults? {
        guard let appGroupId = FileManager.appGroupId else {
            wg_log(.error, staticMessage: "Cannot obtain app group ID from bundle for endpoint locations")
            return nil
        }
        return UserDefaults(suiteName: appGroupId)
    }

    static func locationsByTunnelName() -> [String: EndpointLocation] {
        guard let data = userDefaults?.data(forKey: keyTunnelLocations) else { return [:] }
        return (try? JSONDecoder().decode([String: EndpointLocation].self, from: data)) ?? [:]
    }

    static func location(forTunnelNamed tunnelName: String) -> EndpointLocation? {
        return locationsByTunnelName()[tunnelName]
    }

    static func setLocation(_ location: EndpointLocation?, forTunnelNamed tunnelName: String) {
        var locations = locationsByTunnelName()
        locations[tunnelName] = location
        save(locations)
    }

    /// The user's manually chosen "my location", or nil to approximate from
    /// the device time zone. Setting it also switches the mode to `.manual`
    /// (or back to `.timeZone` when cleared).
    static var userLocationOverride: EndpointLocation? {
        get {
            guard let data = userDefaults?.data(forKey: keyUserLocation) else { return nil }
            return try? JSONDecoder().decode(EndpointLocation.self, from: data)
        }
        set {
            if let newValue = newValue, let data = try? JSONEncoder().encode(newValue) {
                userDefaults?.set(data, forKey: keyUserLocation)
                userDefaults?.set(UserLocationMode.manual.rawValue, forKey: keyUserLocationMode)
            } else {
                userDefaults?.removeObject(forKey: keyUserLocation)
                userDefaults?.set(UserLocationMode.timeZone.rawValue, forKey: keyUserLocationMode)
            }
            notifyChanged()
        }
    }

    /// How "my location" is resolved for the map.
    static var userLocationMode: UserLocationMode {
        get {
            guard let raw = userDefaults?.string(forKey: keyUserLocationMode) else {
                // Migration: a location saved before modes existed is a manual pick.
                return userDefaults?.data(forKey: keyUserLocation) != nil ? .manual : .timeZone
            }
            return UserLocationMode(rawValue: raw) ?? .timeZone
        }
        set {
            userDefaults?.set(newValue.rawValue, forKey: keyUserLocationMode)
            notifyChanged()
        }
    }

    /// Last fix from CoreLocation, kept so the map can draw immediately while a
    /// fresh one is being acquired. Only meaningful in `.deviceLocation` mode.
    static var cachedDeviceLocation: EndpointLocation? {
        get {
            guard let data = userDefaults?.data(forKey: keyDeviceLocation) else { return nil }
            return try? JSONDecoder().decode(EndpointLocation.self, from: data)
        }
        set {
            if let newValue = newValue, let data = try? JSONEncoder().encode(newValue) {
                userDefaults?.set(data, forKey: keyDeviceLocation)
            } else {
                userDefaults?.removeObject(forKey: keyDeviceLocation)
            }
            notifyChanged()
        }
    }

    static func handleTunnelRenamed(oldName: String, newName: String) {
        var locations = locationsByTunnelName()
        guard let moved = locations.removeValue(forKey: oldName) else { return }
        locations[newName] = moved
        save(locations)
    }

    static func handleTunnelRemoved(tunnelName: String) {
        var locations = locationsByTunnelName()
        guard locations.removeValue(forKey: tunnelName) != nil else { return }
        save(locations)
    }

    static func cleanupTunnels(except tunnelNamesToKeep: Set<String>) {
        let locations = locationsByTunnelName()
        let kept = locations.filter { tunnelNamesToKeep.contains($0.key) }
        if kept.count != locations.count {
            save(kept)
        }
    }

    private static func save(_ locations: [String: EndpointLocation]) {
        if let data = try? JSONEncoder().encode(locations) {
            userDefaults?.set(data, forKey: keyTunnelLocations)
        }
        notifyChanged()
    }

    private static func notifyChanged() {
        NotificationCenter.default.post(name: locationsDidChangeNotification, object: nil)
    }
}

// MARK: - Applying picker results

extension EndpointLocationStore {

    /// Applies a `LocationChoice` to "my location", switching mode as needed.
    /// For `.currentDevice` this also kicks off the first CoreLocation fix.
    static func applyUserLocationChoice(_ choice: LocationChoice) {
        switch choice {
        case .clear:
            userLocationOverride = nil
        case .city(let city):
            userLocationOverride = EndpointLocation(city: city)
        case .pinned(let location):
            userLocationOverride = location
        case .currentDevice:
            userLocationMode = .deviceLocation
            UserLocationProvider.refreshDeviceLocationIfNeeded()
        }
    }

    /// Applies a `LocationChoice` to a tunnel's endpoint. `.currentDevice` is
    /// not offered for endpoints and is ignored.
    static func applyEndpointChoice(_ choice: LocationChoice, forTunnelNamed tunnelName: String) {
        switch choice {
        case .clear:
            setLocation(nil, forTunnelNamed: tunnelName)
        case .city(let city):
            setLocation(EndpointLocation(city: city), forTunnelNamed: tunnelName)
        case .pinned(let location):
            setLocation(location, forTunnelNamed: tunnelName)
        case .currentDevice:
            break
        }
    }
}
