// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Per-peer notes about pre-shared keys, in the app group's defaults. Keyed by
/// this device's public key and the peer's, which survive renaming a tunnel.
/// Holds no key material and is never exported. The day a key was set lives
/// in the config itself (`PeerConfiguration.preSharedKeyCreated`); these
/// cover what doesn't belong there. See DESIGN-preshared-keys.md.
enum PreSharedKeyRecords {

    private static let suggestionHiddenKey = "wgnext.preSharedKey.suggestionHidden"
    private static let firstSeenKey = "wgnext.preSharedKey.firstSeen"
    private static let reminderKey = "wgnext.preSharedKey.reminderDays"

    /// Posted when `reminder` changes, for screens that show key ages.
    static let reminderDidChange = Notification.Name("wgnext.preSharedKey.reminderDidChange")

    /// How often to suggest replacing a key; `PreSharedKeyReminder.standard`
    /// until the user picks.
    static var reminder: PreSharedKeyReminder {
        get {
            guard let days = userDefaults?.object(forKey: reminderKey) as? Int else { return .standard }
            return PreSharedKeyReminder(rawValue: days) ?? .standard
        }
        set {
            userDefaults?.set(newValue.rawValue, forKey: reminderKey)
            NotificationCenter.default.post(name: reminderDidChange, object: nil)
        }
    }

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

    private static func id(interface: PublicKey, peer: PublicKey) -> String {
        return interface.base64Key + " " + peer.base64Key
    }

    /// Whether the user said someone else runs this peer's server, so the app
    /// stops suggesting a key for it.
    static func isSuggestionHidden(interface: PublicKey, peer: PublicKey) -> Bool {
        let hidden = userDefaults?.dictionary(forKey: suggestionHiddenKey) as? [String: Bool]
        return hidden?[id(interface: interface, peer: peer)] ?? false
    }

    static func setSuggestionHidden(_ isHidden: Bool, interface: PublicKey, peer: PublicKey) {
        var hidden = userDefaults?.dictionary(forKey: suggestionHiddenKey) as? [String: Bool] ?? [:]
        hidden[id(interface: interface, peer: peer)] = isHidden ? true : nil
        userDefaults?.set(hidden, forKey: suggestionHiddenKey)
    }

    /// For a key the config has no date for: the day the app first showed it,
    /// recorded on the first call. Only approximate: the key may be older, and
    /// a key changed outside the app keeps the earlier day.
    @discardableResult
    static func firstSeen(interface: PublicKey, peer: PublicKey, now: Date = Date()) -> Date {
        let id = id(interface: interface, peer: peer)
        var seen = userDefaults?.dictionary(forKey: firstSeenKey) as? [String: Double] ?? [:]
        if let stored = seen[id] {
            return Date(timeIntervalSince1970: stored)
        }
        let day = PreSharedKeyDate.day(of: now)
        seen[id] = day.timeIntervalSince1970
        userDefaults?.set(seen, forKey: firstSeenKey)
        return day
    }
}
