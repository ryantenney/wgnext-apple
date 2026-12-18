// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit
import UniformTypeIdentifiers

/// Copying a private or preshared key: the text stays on this device (no
/// Universal Clipboard to the user's other devices) and expires after two
/// minutes.
enum SecretPasteboard {

    static let lifetime: TimeInterval = 120

    static func copy(_ text: String) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]],
                                      options: [.localOnly: true,
                                                .expirationDate: Date().addingTimeInterval(lifetime)])
    }

    /// Empties the pasteboard, unless something else was copied after
    /// `changeCount` was read.
    static func clear(ifUnchangedSince changeCount: Int) {
        guard UIPasteboard.general.changeCount == changeCount else { return }
        UIPasteboard.general.items = []
    }
}
