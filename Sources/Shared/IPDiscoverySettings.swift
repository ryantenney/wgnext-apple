// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// User preference and state for IP address discovery. Persisted in the shared
/// app group UserDefaults so the main app, Network Extension, and widget can
/// all access it.
///
/// When enabled, the app asks a lookup server (icanhazip.com unless the user
/// picks another) for the public IP address on tunnel connect. The request is
/// bound to the tunnel interface (`PublicIPFetcher`), so it reports the VPN
/// exit address or fails; it never goes out over Wi-Fi or cellular. Strict
/// privacy (`PrivacySettings`) turns discovery off.
struct IPDiscoverySettings {

    private static let keyEnabled = "ipDiscoveryEnabled"

    private static var userDefaults: UserDefaults? {
        #if os(iOS)
        let key = "app.wgnext.ios.app_group_id"
        #elseif os(macOS)
        let key = "app.wgnext.macos.app_group_id"
        #else
        #error("Unimplemented")
        #endif
        guard let appGroupId = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        return UserDefaults(suiteName: appGroupId)
    }

    /// Whether IP discovery runs: the user's preference, unless strict
    /// privacy is on. Defaults to `false`.
    static var isEnabled: Bool {
        get { return isPreferenceEnabled && !PrivacySettings.isStrict }
        set { isPreferenceEnabled = newValue }
    }

    /// The user's own choice, kept while strict privacy overrides it.
    static var isPreferenceEnabled: Bool {
        get { return userDefaults?.bool(forKey: keyEnabled) ?? false }
        set { userDefaults?.set(newValue, forKey: keyEnabled) }
    }

    /// The lookup server used when the user hasn't chosen one.
    static let defaultDiscoveryURL = URL(string: "https://ipv4.icanhazip.com")!

    private static let keyDiscoveryURL = "ipDiscoveryURL"

    /// The user's lookup server, or nil for `defaultDiscoveryURL`. It must
    /// answer a plain GET with the address as the response body.
    static var customDiscoveryURL: URL? {
        get { return userDefaults?.string(forKey: keyDiscoveryURL).flatMap(validatedDiscoveryURL(from:)) }
        set { userDefaults?.set(newValue?.absoluteString, forKey: keyDiscoveryURL) }
    }

    static var discoveryURL: URL {
        return customDiscoveryURL ?? defaultDiscoveryURL
    }

    /// Parses a user-entered lookup server: an http or https URL with a host.
    /// A bare host name is taken as https.
    static func validatedDiscoveryURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        return components.url
    }

    private static let keyDiscoveredIP = "discoveredPublicIP"

    /// Most recently discovered public IP address. Written by the app, read by
    /// the app and the widget. Hidden while strict privacy is on, so neither
    /// shows it.
    static var discoveredIP: String? {
        get { return PrivacySettings.isStrict ? nil : userDefaults?.string(forKey: keyDiscoveredIP) }
        set { userDefaults?.set(newValue, forKey: keyDiscoveredIP) }
    }
}
