// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Privacy preferences shared by the app, the network extension and the
/// widget, in the app group's defaults.
///
/// Strict privacy is one switch that stops every request and record the app
/// can do without. While it is on:
///
/// - public IP discovery is off and the last discovered address is hidden
///   (`IPDiscoverySettings`)
/// - session history is not recorded (`SessionHistoryStore`)
/// - speed tests record no location, Wi-Fi name or carrier
/// - Map Home doesn't use device location, doesn't look up place names and
///   doesn't offer the map pin picker, whose tiles come from Apple
/// - failover groups don't probe captive.apple.com when traffic stalls
///
/// Each feature's own preference is kept, so turning strict privacy off brings
/// back what the user had chosen. An organization can force it on or off
/// through managed app configuration (`managedConfigurationKey`); the app
/// copies that value into the app group (`syncManagedConfiguration()`) because
/// the extension and the widget can't read the app's managed defaults.
struct PrivacySettings {

    /// Key in the managed app configuration dictionary (iOS) or a forced
    /// preference (macOS) that sets strict privacy for the user.
    static let managedConfigurationKey = "StrictPrivacy"

    private static let keyStrictMode = "strictPrivacyEnabled"
    private static let keyManagedStrictMode = "strictPrivacyManaged"
    private static let keySpeedTestContext = "speedTestRecordsContext"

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

    /// Whether strict privacy is in effect: the organization's setting when
    /// there is one, otherwise the user's.
    static var isStrict: Bool {
        if let managed = managedStrictMode {
            return managed
        }
        return userDefaults?.bool(forKey: keyStrictMode) ?? false
    }

    /// The user's own choice. Ignored while `isManaged`.
    static var isStrictPreferenceEnabled: Bool {
        get { return userDefaults?.bool(forKey: keyStrictMode) ?? false }
        set {
            userDefaults?.set(newValue, forKey: keyStrictMode)
            postChange()
        }
    }

    /// True when an organization sets strict privacy, so the switch can't be
    /// changed in the app.
    static var isManaged: Bool {
        return managedStrictMode != nil
    }

    private static var managedStrictMode: Bool? {
        return userDefaults?.object(forKey: keyManagedStrictMode) as? Bool
    }

    /// Whether a speed test records where it ran: location (reverse-geocoded
    /// by Apple), Wi-Fi network name and cellular carrier. Defaults to off and
    /// is always off under strict privacy. The stored preference is
    /// `speedTestContextPreference`.
    static var recordsSpeedTestContext: Bool {
        return speedTestContextPreference && !isStrict
    }

    static var speedTestContextPreference: Bool {
        get { return userDefaults?.bool(forKey: keySpeedTestContext) ?? false }
        set { userDefaults?.set(newValue, forKey: keySpeedTestContext) }
    }

    /// Posted on the main queue after strict privacy changes in this process.
    static let didChangeNotification = Notification.Name("PrivacySettingsDidChange")

    private static func postChange() {
        let post = { NotificationCenter.default.post(name: didChangeNotification, object: nil) }
        if Thread.isMainThread {
            post()
        } else {
            DispatchQueue.main.async(execute: post)
        }
    }

    /// Copies the organization's setting, if any, into the app group. Call
    /// from the app at launch and whenever its defaults change.
    static func syncManagedConfiguration(from defaults: UserDefaults = .standard) {
        var managed: Bool?
        if let configuration = defaults.dictionary(forKey: "com.apple.configuration.managed"),
           let value = configuration[managedConfigurationKey] as? Bool {
            managed = value
        }
        #if os(macOS)
        if managed == nil, defaults.objectIsForced(forKey: managedConfigurationKey) {
            managed = defaults.bool(forKey: managedConfigurationKey)
        }
        #endif
        guard managed != managedStrictMode else { return }
        if let managed = managed {
            userDefaults?.set(managed, forKey: keyManagedStrictMode)
        } else {
            userDefaults?.removeObject(forKey: keyManagedStrictMode)
        }
        postChange()
    }
}
