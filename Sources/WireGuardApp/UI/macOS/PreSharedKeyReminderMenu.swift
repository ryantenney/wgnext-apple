// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Cocoa

/// The app menu's "Preshared Key Reminder" choices; the Mac has no Settings
/// window. Same values and storage as the iOS setting.
final class PreSharedKeyReminderMenu: NSMenu, NSMenuDelegate {

    init() {
        super.init(title: tr("macMenuPreSharedKeyReminder"))
        delegate = self
        for reminder in PreSharedKeyReminder.allCases {
            let item = NSMenuItem(title: Self.displayName(of: reminder), action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = reminder.rawValue
            addItem(item)
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let current = PreSharedKeyRecords.reminder.rawValue
        for item in items {
            item.state = item.tag == current ? .on : .off
        }
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let reminder = PreSharedKeyReminder(rawValue: sender.tag) else { return }
        PreSharedKeyRecords.reminder = reminder
    }

    private static func displayName(of reminder: PreSharedKeyReminder) -> String {
        switch reminder {
        case .off: return tr("settingsPreSharedKeyReminderOff")
        case .days30: return tr("settingsPreSharedKeyReminder30")
        case .days90: return tr("settingsPreSharedKeyReminder90")
        case .days180: return tr("settingsPreSharedKeyReminder180")
        case .days365: return tr("settingsPreSharedKeyReminder365")
        }
    }
}
