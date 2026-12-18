// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

final class LanguageRedirectTests: XCTestCase {
    func testRussianBecomesUkrainianKeepingTheRegion() {
        XCTAssertEqual(LanguageRedirect.redirected("ru"), "uk")
        XCTAssertEqual(LanguageRedirect.redirected("ru-RU"), "uk-RU")
        XCTAssertEqual(LanguageRedirect.redirected("ru-UA"), "uk-UA")
        XCTAssertEqual(LanguageRedirect.redirected("ru_BY"), "uk_BY")
        XCTAssertEqual(LanguageRedirect.redirected("RU-ru"), "uk-ru")
    }

    func testOtherLanguagesAreLeftAlone() {
        XCTAssertNil(LanguageRedirect.redirected("uk-UA"))
        XCTAssertNil(LanguageRedirect.redirected("en"))
        XCTAssertNil(LanguageRedirect.redirected("rue"), "Rusyn is not Russian")
        XCTAssertNil(LanguageRedirect.redirected("ro-RU"), "only the language part counts")
        XCTAssertNil(LanguageRedirect.redirected(""))
    }

    func testPreferenceListKeepsItsOrder() {
        XCTAssertEqual(LanguageRedirect.redirected(["ru-RU", "en-US"]), ["uk-RU", "en-US"])
        XCTAssertEqual(LanguageRedirect.redirected(["en-US", "ru-RU"]), ["en-US", "uk-RU"])
    }

    func testPreferenceListWithoutRussianIsUnchanged() {
        XCTAssertNil(LanguageRedirect.redirected(["en-US", "de-DE"]))
        XCTAssertNil(LanguageRedirect.redirected([]))
    }
}
