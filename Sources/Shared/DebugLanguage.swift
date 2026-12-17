// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// The language picked in the debug menu, for checking translations without
/// changing the device's language.
///
/// The app itself uses `AppleLanguages` in its own defaults, the same switch as
/// iOS's per-app language setting, so system buttons, dates and numbers follow
/// too. The system reads it at launch, hence the restart. The widget and the
/// network extension have their own defaults; they look the choice up in the app
/// group, through `Bundle.text`.
enum DebugLanguage {
    private static let selectionKey = "wgnext.debug.language"
    private static let systemKey = "AppleLanguages"

    static var sharedDefaults: UserDefaults? {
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

    /// The chosen language code, or nil to follow the device.
    static func selection(in shared: UserDefaults? = sharedDefaults) -> String? {
        return shared?.string(forKey: selectionKey)
    }

    /// Takes effect the next time the app launches. App process only.
    static func select(_ code: String?, app: UserDefaults = .standard, shared: UserDefaults? = sharedDefaults) {
        if let code = code {
            app.set([code], forKey: systemKey)
            shared?.set(code, forKey: selectionKey)
        } else {
            app.removeObject(forKey: systemKey)
            shared?.removeObject(forKey: selectionKey)
        }
    }

    /// Call at launch. Drops the choice where the debug menu is out of reach (a
    /// TestFlight install updated from the App Store), and forgets it when the
    /// language was changed in iOS Settings since.
    static func reconcile(isMenuAvailable: Bool, app: UserDefaults = .standard, shared: UserDefaults? = sharedDefaults) {
        guard let code = selection(in: shared) else { return }
        if app.stringArray(forKey: systemKey)?.first != code {
            shared?.removeObject(forKey: selectionKey)
        } else if !isMenuAvailable {
            select(nil, app: app, shared: shared)
        }
    }

    /// The .lproj folder holding a language's text. English is in Base.
    static func folderName(for code: String) -> String {
        return code == "en" ? "Base" : code
    }
}

extension Bundle {
    /// Where the widget and the network extension look up their text.
    static var text: Bundle {
        guard let code = DebugLanguage.selection(),
              let path = main.path(forResource: DebugLanguage.folderName(for: code), ofType: "lproj") else { return main }
        return Bundle(path: path) ?? main
    }
}
