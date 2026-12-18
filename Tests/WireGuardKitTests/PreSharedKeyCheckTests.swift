// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class PreSharedKeyCheckTests: XCTestCase {

    private let saved = Date(timeIntervalSince1970: 1_800_000_000)

    /// A check whose tunnel went down at the save and came back up 4 s later.
    private func reconnected() -> PreSharedKeyCheck {
        var check = PreSharedKeyCheck(peer: PrivateKey().publicKey, previousKey: PreSharedKey(), previousCreated: nil, savedAt: saved)
        check.noteStatus(isActive: false, now: saved)
        check.noteStatus(isActive: true, now: saved + 4)
        return check
    }

    func testNewHandshakeMeansAccepted() {
        var check = reconnected()
        check.update(lastHandshake: saved + 5, txBytes: 148, rxBytes: 92, now: saved + 6)
        XCTAssertEqual(check.verdict, .accepted)
    }

    func testHandshakeFromBeforeTheSaveDoesNotCount() {
        var check = reconnected()
        check.update(lastHandshake: saved - 30, txBytes: 0, rxBytes: 0, now: saved + 6)
        XCTAssertEqual(check.verdict, .waiting)
    }

    func testNothingCountsUntilTheTunnelReconnects() {
        var check = PreSharedKeyCheck(peer: PrivateKey().publicKey, previousKey: nil, previousCreated: nil, savedAt: saved)
        check.noteStatus(isActive: false, now: saved)
        check.update(lastHandshake: saved + 5, txBytes: 592, rxBytes: 0, now: saved + 60)
        XCTAssertEqual(check.verdict, .waiting)
        XCTAssertNil(check.reconnectedAt)
    }

    func testSendingWithoutAnAnswerMeansRejectedAfterSettling() {
        var check = reconnected()
        check.update(lastHandshake: nil, txBytes: 592, rxBytes: 0, now: saved + 4 + 10)
        XCTAssertEqual(check.verdict, .waiting)
        check.update(lastHandshake: nil, txBytes: 888, rxBytes: 0, now: saved + 4 + PreSharedKeyCheck.settleTime)
        XCTAssertEqual(check.verdict, .rejected)
    }

    func testAnIdleTunnelIsInconclusive() {
        var check = reconnected()
        check.update(lastHandshake: nil, txBytes: 0, rxBytes: 0, now: saved + 60)
        XCTAssertEqual(check.verdict, .waiting)
        check.update(lastHandshake: nil, txBytes: 0, rxBytes: 0, now: saved + PreSharedKeyCheck.giveUpTime)
        XCTAssertEqual(check.verdict, .unknown)
    }

    func testRejectedTurnsAcceptedOnceTheServerHasTheKey() {
        var check = reconnected()
        check.update(lastHandshake: nil, txBytes: 592, rxBytes: 0, now: saved + 30)
        XCTAssertEqual(check.verdict, .rejected)
        check.update(lastHandshake: nil, txBytes: 888, rxBytes: 0, now: saved + PreSharedKeyCheck.giveUpTime + 10)
        XCTAssertEqual(check.verdict, .rejected)
        check.update(lastHandshake: saved + 200, txBytes: 1036, rxBytes: 92, now: saved + 201)
        XCTAssertEqual(check.verdict, .accepted)
    }

    func testAcceptedIsFinal() {
        var check = reconnected()
        check.update(lastHandshake: saved + 5, txBytes: 148, rxBytes: 92, now: saved + 6)
        check.update(lastHandshake: saved + 5, txBytes: 900, rxBytes: 0, now: saved + 60)
        XCTAssertEqual(check.verdict, .accepted)
    }

    /// Measured with two wireguard-go devices whose preshared keys differ: the
    /// initiator sends handshakes, the responder's replies fail to decrypt and
    /// aren't counted, so tx_bytes=592, rx_bytes=0 and no handshake.
    func testWireGuardGoMismatchIsRejected() {
        var check = reconnected()
        check.update(lastHandshake: nil, txBytes: 592, rxBytes: 0, now: saved + 4 + PreSharedKeyCheck.settleTime)
        XCTAssertEqual(check.verdict, .rejected)
    }

    func testReconnectingIsRecordedOnce() {
        var check = reconnected()
        check.noteStatus(isActive: false, now: saved + 20)
        check.noteStatus(isActive: true, now: saved + 25)
        XCTAssertEqual(check.reconnectedAt, saved + 4)
    }
}
