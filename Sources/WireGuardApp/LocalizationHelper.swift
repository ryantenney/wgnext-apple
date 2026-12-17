// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import Foundation

// Base.lproj holds the complete English text. Foundation only looks in the .lproj
// of the language in use, so a key that language lacks would come back verbatim.
private let baseBundle = Bundle.main.path(forResource: "Base", ofType: "lproj").flatMap { Bundle(path: $0) }

func tr(_ key: String) -> String {
    let baseText = baseBundle?.localizedString(forKey: key, value: nil, table: nil)
    return Bundle.main.localizedString(forKey: key, value: baseText, table: nil)
}

func tr(format: String, _ arguments: CVarArg...) -> String {
    return String(format: tr(format), arguments: arguments)
}
