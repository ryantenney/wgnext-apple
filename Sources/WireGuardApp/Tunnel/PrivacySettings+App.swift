// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
#if os(iOS)
import WidgetKit
#endif

/// App-side upkeep for `PrivacySettings`: copying the organization's managed
/// setting into the app group, and refreshing what shows the public IP when
/// strict privacy changes.
extension PrivacySettings {

    private static var observers = [NSObjectProtocol]()

    /// Call once at launch.
    static func startMonitoring() {
        guard observers.isEmpty else { return }
        syncManagedConfiguration()
        let center = NotificationCenter.default
        // Managed app configuration arrives as a change to the app's own
        // defaults, possibly while the app is running.
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            syncManagedConfiguration()
        })
        observers.append(center.addObserver(forName: didChangeNotification, object: nil, queue: .main) { _ in
            strictModeDidChange()
        })
    }

    private static func strictModeDidChange() {
        if isStrict {
            // A cache, not a record: drop it rather than keep it hidden.
            IPDiscoverySettings.discoveredIP = nil
        }
        #if os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
