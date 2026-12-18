// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class PreSharedKeyDateTests: XCTestCase {

    private let interfaceKey = PrivateKey()
    private let peerKey = PrivateKey().publicKey
    private let preSharedKey = PreSharedKey()
    /// Noon on 2026-12-18 in the current time zone, whichever it is.
    private let now = PreSharedKeyDateTests.local(2026, 12, 18, hour: 12)

    private static func local(_ year: Int, _ month: Int, _ day: Int, hour: Int, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func day(_ string: String) -> Date {
        return PreSharedKeyDate.date(from: string)!
    }

    private func config(peerLines: [String], interfaceLines: [String] = []) -> String {
        return (["[Interface]", "PrivateKey = \(interfaceKey.base64Key)"] + interfaceLines +
                ["", "[Peer]", "PublicKey = \(peerKey.base64Key)"] + peerLines).joined(separator: "\n")
    }

    private func parse(_ text: String) throws -> TunnelConfiguration {
        return try TunnelConfiguration(fromWgQuickConfig: text, called: "test")
    }

    private func peer(key: PreSharedKey?, created: Date? = nil) -> PeerConfiguration {
        var peer = PeerConfiguration(publicKey: peerKey)
        peer.preSharedKey = key
        peer.preSharedKeyCreated = created
        return peer
    }

    // MARK: - wg-quick text

    func testCommentRoundTrips() throws {
        let parsed = try parse(config(peerLines: ["PresharedKey = \(preSharedKey.base64Key)",
                                                  "# PresharedKeyCreated = 2026-11-02"]))
        XCTAssertEqual(parsed.peers[0].preSharedKeyCreated, day("2026-11-02"))

        let text = parsed.asWgQuickConfig()
        XCTAssertTrue(text.contains("PresharedKey = \(preSharedKey.base64Key)\n# PresharedKeyCreated = 2026-11-02\n"))
        XCTAssertEqual(try parse(text).peers[0].preSharedKeyCreated, day("2026-11-02"))
    }

    func testOtherClientsSeeOnlyStandardKeys() throws {
        var peer = peer(key: preSharedKey, created: day("2026-11-02"))
        peer.allowedIPs = [IPAddressRange(from: "0.0.0.0/0")!]
        let text = TunnelConfiguration(name: "test", interface: InterfaceConfiguration(privateKey: interfaceKey), peers: [peer]).asWgQuickConfig()
        let standard: Set<String> = ["privatekey", "publickey", "presharedkey", "allowedips"]
        for line in text.split(separator: "\n") {
            // What wg-quick and the other WireGuard apps read: text before a '#'.
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            guard let equals = content.firstIndex(of: "=") else { continue }
            let key = content[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
            XCTAssertTrue(standard.contains(key), "non-standard key \(key)")
        }
        XCTAssertTrue(text.contains("# PresharedKeyCreated = 2026-11-02"))
    }

    func testMalformedCommentsAreIgnored() throws {
        for comment in ["# PresharedKeyCreated = 2026-02-30", "# PresharedKeyCreated = yesterday",
                        "# PresharedKeyCreated = 2026-1-2", "# PresharedKeyCreated = 2026-01-02 12:00",
                        "# created 2026-01-02", "# PresharedKeyCreated"] {
            let parsed = try parse(config(peerLines: ["PresharedKey = \(preSharedKey.base64Key)", comment]))
            XCTAssertNil(parsed.peers[0].preSharedKeyCreated, comment)
        }
    }

    func testCommentKeyIsCaseInsensitiveAndSpacingFree() throws {
        let parsed = try parse(config(peerLines: ["#presharedkeycreated=2026-01-02", "PresharedKey = \(preSharedKey.base64Key)"]))
        XCTAssertEqual(parsed.peers[0].preSharedKeyCreated, day("2026-01-02"))
    }

    func testFirstCommentWins() throws {
        let parsed = try parse(config(peerLines: ["PresharedKey = \(preSharedKey.base64Key)",
                                                  "# PresharedKeyCreated = 2026-01-02",
                                                  "# PresharedKeyCreated = 2026-03-04"]))
        XCTAssertEqual(parsed.peers[0].preSharedKeyCreated, day("2026-01-02"))
    }

    func testFutureDateBecomesToday() {
        XCTAssertEqual(PreSharedKeyDate.date(fromCommentLine: "# PresharedKeyCreated = 2099-01-01", now: now), day("2026-12-18"))
    }

    func testDateWithoutKeyIsDropped() throws {
        let parsed = try parse(config(peerLines: ["# PresharedKeyCreated = 2026-01-02"]))
        XCTAssertNil(parsed.peers[0].preSharedKeyCreated)
        XCTAssertFalse(parsed.asWgQuickConfig().contains("PresharedKeyCreated"))
    }

    func testCommentOutsidePeerSectionIsIgnored() throws {
        let parsed = try parse(config(peerLines: ["PresharedKey = \(preSharedKey.base64Key)"],
                                      interfaceLines: ["# PresharedKeyCreated = 2026-01-02"]))
        XCTAssertNil(parsed.peers[0].preSharedKeyCreated)
    }

    func testTodayIsTheLocalDate() {
        XCTAssertEqual(PreSharedKeyDate.string(from: PreSharedKeyDate.day(of: Self.local(2026, 12, 18, hour: 0, minute: 5))), "2026-12-18")
        XCTAssertEqual(PreSharedKeyDate.string(from: PreSharedKeyDate.day(of: Self.local(2026, 12, 18, hour: 23, minute: 55))), "2026-12-18")
    }

    func testDaysDoNotDependOnTheTimeZone() {
        // Held as midnight UTC, so a day read in one zone is written back unchanged in another.
        XCTAssertEqual(day("2026-11-02").timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400), 0)
        XCTAssertEqual(PreSharedKeyDate.string(from: day("2026-11-02")), "2026-11-02")
    }

    // MARK: - Age and reminders

    func testDaysOldCountsWholeDays() {
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2026-12-18"), now: now), 0)
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2026-12-17"), now: Self.local(2026, 12, 18, hour: 0, minute: 5)), 1)
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2026-12-17"), now: Self.local(2026, 12, 17, hour: 23, minute: 55)), 0)
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2026-09-19"), now: now), 90)
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2025-12-18"), now: now), 365)
        // Across a daylight saving change.
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2026-03-01"), now: Self.local(2026, 3, 31, hour: 12)), 30)
        // A date ahead of today is not negative.
        XCTAssertEqual(PreSharedKeyDate.daysOld(day("2026-12-25"), now: now), 0)
    }

    func testReminderIsDueFromTheIntervalOn() {
        XCTAssertFalse(PreSharedKeyReminder.days90.isDue(setOn: day("2026-09-20"), now: now))
        XCTAssertTrue(PreSharedKeyReminder.days90.isDue(setOn: day("2026-09-19"), now: now))
        XCTAssertTrue(PreSharedKeyReminder.days30.isDue(setOn: day("2026-11-18"), now: now))
        XCTAssertFalse(PreSharedKeyReminder.off.isDue(setOn: day("2020-01-01"), now: now))
        XCTAssertEqual(PreSharedKeyReminder.standard, .days90)
    }

    // MARK: - Stamping

    func testNewTunnelKeepsTheFileDateOrUsesToday() {
        let dated = PreSharedKeyDate.stamped([peer(key: preSharedKey, created: day("2026-11-02"))], previous: nil, now: now)
        XCTAssertEqual(dated[0].preSharedKeyCreated, day("2026-11-02"))

        let undated = PreSharedKeyDate.stamped([peer(key: preSharedKey)], previous: nil, now: now)
        XCTAssertEqual(undated[0].preSharedKeyCreated, day("2026-12-18"))
    }

    func testUnchangedKeyKeepsItsDate() {
        let previous = [peer(key: preSharedKey, created: day("2026-11-02"))]
        // The iOS editor rebuilds peers without dates.
        XCTAssertEqual(PreSharedKeyDate.stamped([peer(key: preSharedKey)], previous: previous, now: now)[0].preSharedKeyCreated,
                       day("2026-11-02"))
        // A date edited in the macOS text editor.
        XCTAssertEqual(PreSharedKeyDate.stamped([peer(key: preSharedKey, created: day("2026-10-01"))], previous: previous, now: now)[0].preSharedKeyCreated,
                       day("2026-10-01"))
    }

    func testUnchangedUndatedKeyStaysUndated() {
        let stamped = PreSharedKeyDate.stamped([peer(key: preSharedKey)], previous: [peer(key: preSharedKey)], now: now)
        XCTAssertNil(stamped[0].preSharedKeyCreated)
    }

    func testChangedKeyGetsToday() {
        let previous = [peer(key: preSharedKey, created: day("2026-11-02"))]
        // The old key's comment left in place beside a new key.
        let stale = PreSharedKeyDate.stamped([peer(key: PreSharedKey(), created: day("2026-11-02"))], previous: previous, now: now)
        XCTAssertEqual(stale[0].preSharedKeyCreated, day("2026-12-18"))

        let added = PreSharedKeyDate.stamped([peer(key: preSharedKey)], previous: [peer(key: nil)], now: now)
        XCTAssertEqual(added[0].preSharedKeyCreated, day("2026-12-18"))
    }

    func testChangedKeyWithNewlyWrittenDateKeepsIt() {
        let previous = [peer(key: preSharedKey, created: day("2026-11-02"))]
        let stamped = PreSharedKeyDate.stamped([peer(key: PreSharedKey(), created: day("2026-12-01"))], previous: previous, now: now)
        XCTAssertEqual(stamped[0].preSharedKeyCreated, day("2026-12-01"))
    }

    func testRemovedKeyLosesItsDate() {
        let stamped = PreSharedKeyDate.stamped([peer(key: nil, created: day("2026-11-02"))],
                                               previous: [peer(key: preSharedKey, created: day("2026-11-02"))], now: now)
        XCTAssertNil(stamped[0].preSharedKeyCreated)
    }

    // MARK: - Equality

    func testDateOnlyChangeIsSavedWithoutRestart() {
        let interface = InterfaceConfiguration(privateKey: interfaceKey)
        let before = TunnelConfiguration(name: "test", interface: interface, peers: [peer(key: preSharedKey, created: day("2026-11-02"))])
        let after = TunnelConfiguration(name: "test", interface: interface, peers: [peer(key: preSharedKey, created: day("2026-10-01"))])
        XCTAssertEqual(before, after)
        XCTAssertTrue(before.isEqualIgnoringOnDemandRules(after))
        XCTAssertFalse(before.hasSamePreSharedKeyDates(as: after))
        XCTAssertTrue(before.hasSamePreSharedKeyDates(as: before))
    }
}
