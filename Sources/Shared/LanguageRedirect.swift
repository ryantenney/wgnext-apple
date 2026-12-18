// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Languages WGnext has no translation for that are shown in another one: a
/// device set to Russian gets the Ukrainian text.
///
/// Apple has no setting for this. With no ru.lproj in the bundle, Russian would
/// fall through to the next preferred language or to English. The app applies the
/// redirect to its own process before anything else runs (`applyToProcess`), so
/// its text, system controls, dates and numbers all follow. The widget and the
/// network extension have no `main` of their own: they look text up through
/// `Bundle.text` and format dates with `Locale.text`. Permission prompts are shown
/// by iOS straight from the bundle and stay in the fallback language.
enum LanguageRedirect {
    /// Language code → the language shown instead.
    static let redirects = ["ru": "uk"]

    private static let languagesKey = "AppleLanguages"
    private static let localeKey = "AppleLocale"

    /// "ru-RU" → "uk-RU", "ru_UA" → "uk_UA". Nil when the language has no redirect.
    static func redirected(_ identifier: String) -> String? {
        let language = identifier.prefix { $0 != "-" && $0 != "_" }
        guard let target = redirects[language.lowercased()] else { return nil }
        return target + identifier.dropFirst(language.count)
    }

    /// The preference list with each redirected language replaced, or nil when
    /// nothing in it is redirected.
    static func redirected(_ languages: [String]) -> [String]? {
        let result = languages.map { redirected($0) ?? $0 }
        return result == languages ? nil : result
    }

    /// App processes only, first thing in `main`, before anything looks up text or
    /// formats a date. Puts the redirected languages and locale in this process's
    /// argument domain, as `-AppleLanguages` on the command line would. Nothing is
    /// stored, so a later change of the device's language still applies.
    static func applyToProcess(_ defaults: UserDefaults = .standard) {
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var changed = false
        if let languages = redirected(Locale.preferredLanguages) {
            arguments[languagesKey] = languages
            changed = true
        }
        if let locale = defaults.string(forKey: localeKey), let redirectedLocale = redirected(locale) {
            arguments[localeKey] = redirectedLocale
            changed = true
        }
        if changed {
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
    }

    /// The language the widget and the network extension show when it differs from
    /// the one the system picked for them: the debug menu's choice, or a redirect.
    /// A localization name, as in `Bundle.localizations`.
    static var textLanguageOverride: String? {
        if let code = DebugLanguage.selection() { return redirected(code) ?? code }
        guard let languages = redirected(Locale.preferredLanguages) else { return nil }
        return Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: languages).first
    }
}

extension Bundle {
    /// Where the widget and the network extension look up their text.
    static var text: Bundle {
        guard let code = LanguageRedirect.textLanguageOverride,
              let path = main.path(forResource: DebugLanguage.folderName(for: code), ofType: "lproj") else { return main }
        return Bundle(path: path) ?? main
    }
}

extension Locale {
    /// For dates and numbers shown next to `Bundle.text` text in the widget: the
    /// current locale, in the language of that text.
    static var text: Locale {
        guard let code = LanguageRedirect.textLanguageOverride else { return .current }
        let language = code == "Base" ? "en" : code
        guard let region = Locale.current.regionCode else { return Locale(identifier: language) }
        return Locale(identifier: "\(language)_\(region)")
    }
}
