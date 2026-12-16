// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import UserNotifications

/// Asks for permission to post the app's local notifications (disconnect,
/// failover and Wi-Fi sign-in alerts).
enum NotificationAuthorization {

    /// Calls `completion` on the main queue with whether notifications may be
    /// posted, showing the system prompt the first time. A previous refusal
    /// reports false without prompting.
    static func request(completion: @escaping (Bool) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    completion(true)
                case .notDetermined:
                    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        DispatchQueue.main.async { completion(granted) }
                    }
                default:
                    completion(false)
                }
            }
        }
    }
}
