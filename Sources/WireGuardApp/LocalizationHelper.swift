// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import Foundation

// Base.lproj holds the complete English text. Foundation only looks in the .lproj
// of the language in use, so a key that language lacks would come back verbatim.
private let baseBundle = Bundle.main.path(forResource: "Base", ofType: "lproj").flatMap { Bundle(path: $0) }

private let englishTextMarker = "WGnext.englishText"

func tr(_ key: String) -> String {
    let baseText = baseBundle?.localizedString(forKey: key, value: nil, table: nil)
    if let baseText = baseText, Thread.current.threadDictionary[englishTextMarker] != nil {
        return baseText
    }
    return Bundle.main.localizedString(forKey: key, value: baseText, table: nil)
}

func tr(format: String, _ arguments: CVarArg...) -> String {
    return String(format: tr(format), arguments: arguments)
}

/// The locale for numbers, dates and durations shown next to `tr` text: the user's
/// own, or US English inside `withEnglishText`.
var textLocale: Locale {
    return Thread.current.threadDictionary[englishTextMarker] != nil ? Locale(identifier: "en_US") : .current
}

/// Runs `body` with every `tr` call on this thread returning the English text,
/// for output that is read by someone other than the user.
func withEnglishText<T>(_ body: () -> T) -> T {
    let threadDictionary = Thread.current.threadDictionary
    let previous = threadDictionary[englishTextMarker]
    threadDictionary[englishTextMarker] = true
    defer { threadDictionary[englishTextMarker] = previous }
    return body()
}
