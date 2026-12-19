// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class IPDiscoverySettingsTests: XCTestCase {

    func testBareHostBecomesHTTPS() {
        XCTAssertEqual(IPDiscoverySettings.validatedDiscoveryURL(from: "ip.example.com")?.absoluteString, "https://ip.example.com")
    }

    func testHTTPAndHTTPSWithPortPathAndQueryAreKept() {
        XCTAssertEqual(IPDiscoverySettings.validatedDiscoveryURL(from: "http://10.0.0.1:8080")?.absoluteString, "http://10.0.0.1:8080")
        XCTAssertEqual(IPDiscoverySettings.validatedDiscoveryURL(from: " https://ip.example.com/ip?v=4 ")?.absoluteString,
                       "https://ip.example.com/ip?v=4")
    }

    func testOtherSchemesCredentialsAndEmptyTextAreRejected() {
        XCTAssertNil(IPDiscoverySettings.validatedDiscoveryURL(from: ""))
        XCTAssertNil(IPDiscoverySettings.validatedDiscoveryURL(from: "ftp://ip.example.com"))
        XCTAssertNil(IPDiscoverySettings.validatedDiscoveryURL(from: "javascript:alert(1)"))
        XCTAssertNil(IPDiscoverySettings.validatedDiscoveryURL(from: "https://user:secret@ip.example.com"))
    }

    func testDefaultsWithoutAnAppGroup() {
        // The test bundle has no app group, so every preference reads as its default.
        XCTAssertFalse(PrivacySettings.isStrict)
        XCTAssertFalse(PrivacySettings.recordsSpeedTestContext)
        XCTAssertFalse(IPDiscoverySettings.isEnabled)
        XCTAssertEqual(IPDiscoverySettings.discoveryURL, IPDiscoverySettings.defaultDiscoveryURL)
    }
}
