// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// How often to suggest replacing a preshared key. Shown on the key's row in
/// tunnel detail only: no notifications or badges. See DESIGN-preshared-keys.md.
enum PreSharedKeyReminder: Int, CaseIterable {
    case off = 0
    case days30 = 30
    case days90 = 90
    case days180 = 180
    case days365 = 365

    static let standard = PreSharedKeyReminder.days90

    /// Whether a key set on `day` is due for replacing.
    func isDue(setOn day: Date, now: Date = Date()) -> Bool {
        return self != .off && PreSharedKeyDate.daysOld(day, now: now) >= rawValue
    }
}
