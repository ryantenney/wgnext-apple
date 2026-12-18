// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class PreSharedKeyCheckCodeTests: XCTestCase {

    func testCheckCodeMatchesTheServerCommand() {
        // printf '%s' 'YWJj…ZWY=' | sha256sum | cut -c1-6 prints 5ff9aa.
        let key = PreSharedKey(base64Key: "YWJjZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXphYmNkZWY=")!
        XCTAssertEqual(key.checkCode, "5ff9aa")
    }

    func testCheckCodeIsSixLowercaseHexDigits() {
        let code = PreSharedKey().checkCode
        XCTAssertEqual(code.count, 6)
        XCTAssertTrue(code.allSatisfy { "0123456789abcdef".contains($0) })
    }

    func testCommandNamesThisDevice() {
        let command = PreSharedKey.checkCodeCommand(devicePublicKey: "oXjrPullV7iSgvlnuDCJrUTsv6l/5XN0mjE8g8kvaFs=")
        XCTAssertEqual(command, "wg show wg0 preshared-keys | awk '$1==\"oXjrPullV7iSgvlnuDCJrUTsv6l/5XN0mjE8g8kvaFs=\" {printf \"%s\", $2}' | sha256sum | cut -c1-6")
    }
}
