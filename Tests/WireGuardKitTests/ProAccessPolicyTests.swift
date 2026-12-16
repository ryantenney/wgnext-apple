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
}
