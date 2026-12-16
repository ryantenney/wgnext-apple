// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Persisted state of the first-run onboarding flow.
enum OnboardingSettings {
    private static let completedKey = "wgnext.onboarding.completed"
    private static let topicsKey = "wgnext.onboarding.topics"
    private static let forceKey = "wgnext.onboarding.force"

    /// True once the flow has been finished or skipped, or once the app has
    /// seen that the user already has tunnels.
    static var isCompleted: Bool {
        get { UserDefaults.standard.bool(forKey: completedKey) }
        set { UserDefaults.standard.set(newValue, forKey: completedKey) }
    }

    /// The topics the user picked last time, so replaying the flow from
    /// Settings starts from their choice. Nil until they have made one.
    static var selectedTopics: Set<OnboardingTopic>? {
        get {
            guard let rawValues = UserDefaults.standard.stringArray(forKey: topicsKey) else { return nil }
            return Set(rawValues.compactMap { OnboardingTopic(rawValue: $0) })
        }
        set {
            if let newValue = newValue {
                UserDefaults.standard.set(newValue.map { $0.rawValue }.sorted(), forKey: topicsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: topicsKey)
            }
        }
    }

    /// Development aid: launching with `-wgnext.onboarding.force YES` shows the
    /// full flow on every launch, including in the simulator where the mock
    /// tunnels would otherwise suppress it.
    static var isForcedAtLaunch: Bool {
        return UserDefaults.standard.bool(forKey: forceKey)
    }
}
