// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import XCTest

class ProAccessPolicyTests: XCTestCase {

    private func access(gating: Bool, test: Bool = false, purchased: Bool = false, forceLocked: Bool = false) -> ProAccess {
        return ProAccessPolicy.access(gatingCompiled: gating, isTestEnvironment: test,
                                      hasPurchase: purchased, forceLocked: forceLocked)
    }

    // MARK: - Dev builds

    /// A build without STORE_GATING is unlocked whatever else is true.
    func testUngatedBuildIsAlwaysUnlocked() {
        for test in [false, true] {
            for purchased in [false, true] {
                for forceLocked in [false, true] {
                    XCTAssertEqual(access(gating: false, test: test, purchased: purchased, forceLocked: forceLocked),
                                   .unlocked(.ungatedBuild))
                }
            }
        }
    }

    // MARK: - Store builds

    func testProductionInstallWithoutPurchaseIsLocked() {
        XCTAssertEqual(access(gating: true), .locked)
        XCTAssertFalse(access(gating: true).isUnlocked)
    }

    func testPurchaseUnlocksProduction() {
        XCTAssertEqual(access(gating: true, purchased: true), .unlocked(.purchased))
    }

    func testTestFlightIsUnlockedWithoutPurchase() {
        XCTAssertEqual(access(gating: true, test: true), .unlocked(.testBuild))
        XCTAssertTrue(access(gating: true, test: true).isUnlocked)
    }

    /// A sandbox purchase reads as purchased, so the paywall shows its
    /// purchased state to testers and to App Review.
    func testPurchaseInTestBuildReportsPurchased() {
        XCTAssertEqual(access(gating: true, test: true, purchased: true), .unlocked(.purchased))
    }

    func testForceLockedMakesATestBuildBehaveLikeProduction() {
        XCTAssertEqual(access(gating: true, test: true, forceLocked: true), .locked)
        XCTAssertEqual(access(gating: true, test: true, purchased: true, forceLocked: true), .unlocked(.purchased))
    }

    /// The override must never lock a production install that paid.
    func testForceLockedDoesNotAffectProductionPurchase() {
        XCTAssertEqual(access(gating: true, purchased: true, forceLocked: true), .unlocked(.purchased))
    }

    // MARK: - Environment and product identifier

    func testSandboxReceiptNameMarksTestEnvironment() {
        let sandbox = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/X/StoreKit/sandboxReceipt")
        let production = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/X/StoreKit/receipt")
        XCTAssertTrue(ProAccessPolicy.receiptIndicatesSandbox(sandbox))
        XCTAssertFalse(ProAccessPolicy.receiptIndicatesSandbox(production))
        XCTAssertFalse(ProAccessPolicy.receiptIndicatesSandbox(nil))
    }

    func testProductIdentifierFollowsBundleIdentifier() {
        XCTAssertEqual(ProAccessPolicy.productIdentifier(bundleIdentifier: "com.example.wgnext"), "com.example.wgnext.pro")
    }

    // MARK: - Saving

    private let locked = ProAccess.locked
    private let unlocked = ProAccess.unlocked(.purchased)

    private func warmSpare(enabled: Bool, probePort: UInt16 = 51821) -> WarmSpareSettings {
        var settings = WarmSpareSettings()
        settings.enabled = enabled
        settings.probePort = probePort
        return settings
    }

    private func warmSpareChange(from old: WarmSpareSettings?, to new: WarmSpareSettings?) -> ProChange {
        return .settings(.warmSpare, from: old, to: new) { $0.enabled }
    }

    func testUnlockedMaySaveAnything() {
        let changes: [ProChange] = [
            .createGroup(.failoverGroups),
            .changeGroup(.tunnelInTunnel),
            warmSpareChange(from: nil, to: warmSpare(enabled: true)),
            .settings(.failoverGroups, from: FailoverSettings(), to: FailoverSettings(hotSpare: true))
        ]
        for change in changes {
            XCTAssertNil(ProAccessPolicy.lockedFeature(for: change, access: unlocked), "\(change)")
        }
    }

    /// Creating or editing a group needs Pro, even an edit that changes nothing.
    func testLockedGroupsCannotBeCreatedOrChanged() {
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: .createGroup(.failoverGroups), access: locked), .failoverGroups)
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: .changeGroup(.failoverGroups), access: locked), .failoverGroups)
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: .createGroup(.tunnelInTunnel), access: locked), .tunnelInTunnel)
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: .changeGroup(.tunnelInTunnel), access: locked), .tunnelInTunnel)
    }

    func testLockedFailoverSettingsCannotChange() {
        let current = FailoverSettings()
        var changed = current
        changed.hotSpare.toggle()
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: .settings(.failoverGroups, from: current, to: changed), access: locked),
                       .failoverGroups)
        // A group's settings never "turn off", so nothing else is free.
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: .settings(.failoverGroups, from: nil, to: current), access: locked),
                       .failoverGroups)
    }

    /// Saving the stored value again is not a change.
    func testLockedMayResaveUnchangedSettings() {
        XCTAssertNil(ProAccessPolicy.lockedFeature(for: .settings(.failoverGroups, from: FailoverSettings(), to: FailoverSettings()),
                                                   access: locked))
        XCTAssertNil(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: warmSpare(enabled: true), to: warmSpare(enabled: true)),
                                                   access: locked))
        XCTAssertNil(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: nil, to: nil), access: locked))
    }

    func testLockedWarmSpareCannotBeTurnedOnOrChangedWhileOn() {
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: nil, to: warmSpare(enabled: true)), access: locked),
                       .warmSpare)
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: warmSpare(enabled: false), to: warmSpare(enabled: true)),
                                                     access: locked),
                       .warmSpare)
        XCTAssertEqual(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: warmSpare(enabled: true),
                                                                          to: warmSpare(enabled: true, probePort: 4000)),
                                                     access: locked),
                       .warmSpare)
    }

    /// Someone who lost Pro can always turn warm spare off or remove it.
    func testLockedMayTurnWarmSpareOffOrRemoveIt() {
        XCTAssertNil(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: warmSpare(enabled: true), to: warmSpare(enabled: false)),
                                                   access: locked))
        XCTAssertNil(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: warmSpare(enabled: true),
                                                                        to: warmSpare(enabled: false, probePort: 4000)),
                                                   access: locked))
        XCTAssertNil(ProAccessPolicy.lockedFeature(for: warmSpareChange(from: warmSpare(enabled: true), to: nil), access: locked))
    }
}
