// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

final class DebugLanguageTests: XCTestCase {
    private let suiteNames = ["DebugLanguageTests.app", "DebugLanguageTests.shared"]
    private var app = UserDefaults()
    private var shared = UserDefaults()

    override func setUpWithError() throws {
        suiteNames.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        app = try XCTUnwrap(UserDefaults(suiteName: suiteNames[0]))
        shared = try XCTUnwrap(UserDefaults(suiteName: suiteNames[1]))
    }

    override func tearDown() {
        suiteNames.forEach { UserDefaults().removePersistentDomain(forName: $0) }
    }

    /// What the app's own defaults hold, leaving out the device-wide setting.
    private var appLanguages: [String]? {
        return UserDefaults().persistentDomain(forName: suiteNames[0])?["AppleLanguages"] as? [String]
    }

    func testSelectingSetsBothPlaces() {
        DebugLanguage.select("fr", app: app, shared: shared)
        XCTAssertEqual(appLanguages, ["fr"])
        XCTAssertEqual(DebugLanguage.selection(in: shared), "fr")
    }

    func testFollowingTheDeviceClearsBothPlaces() {
        DebugLanguage.select("fr", app: app, shared: shared)
        DebugLanguage.select(nil, app: app, shared: shared)
        XCTAssertNil(appLanguages)
        XCTAssertNil(DebugLanguage.selection(in: shared))
    }

    func testSelectionSurvivesLaunchWhileTheMenuIsAvailable() {
        DebugLanguage.select("ja", app: app, shared: shared)
        DebugLanguage.reconcile(isMenuAvailable: true, app: app, shared: shared)
        XCTAssertEqual(appLanguages, ["ja"])
        XCTAssertEqual(DebugLanguage.selection(in: shared), "ja")
    }

    func testChoiceOfALanguageNoLongerShippedIsDropped() {
        DebugLanguage.select("ru", app: app, shared: shared)
        DebugLanguage.reconcile(isMenuAvailable: true, app: app, shared: shared)
        XCTAssertNil(appLanguages)
        XCTAssertNil(DebugLanguage.selection(in: shared))
    }

    func testAppStoreInstallDropsALeftoverSelection() {
        DebugLanguage.select("ja", app: app, shared: shared)
        DebugLanguage.reconcile(isMenuAvailable: false, app: app, shared: shared)
        XCTAssertNil(appLanguages)
        XCTAssertNil(DebugLanguage.selection(in: shared))
    }

    func testLanguageSetInSystemSettingsIsLeftAlone() {
        app.set(["es-ES"], forKey: "AppleLanguages")
        DebugLanguage.reconcile(isMenuAvailable: false, app: app, shared: shared)
        XCTAssertEqual(appLanguages, ["es-ES"])
    }

    func testLaterChangeInSystemSettingsWins() {
        DebugLanguage.select("ja", app: app, shared: shared)
        app.set(["es-ES"], forKey: "AppleLanguages")
        DebugLanguage.reconcile(isMenuAvailable: true, app: app, shared: shared)
        XCTAssertEqual(appLanguages, ["es-ES"])
        XCTAssertNil(DebugLanguage.selection(in: shared))
    }

    func testEnglishTextIsInBase() {
        XCTAssertEqual(DebugLanguage.folderName(for: "en"), "Base")
        XCTAssertEqual(DebugLanguage.folderName(for: "zh-Hans"), "zh-Hans")
    }
}
