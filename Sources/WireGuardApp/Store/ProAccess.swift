// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// The features that the App Store build sells as "WGnext Pro".
///
/// Only creating and changing these is gated, and only in the app. The network
/// extension runs whatever configuration it is handed, so a group or warm spare
/// that already exists keeps working without Pro. See `DESIGN-pro-unlock.md`.
enum ProFeature: String, CaseIterable {
    case failoverGroups
    case tunnelInTunnel
    case warmSpare
}

/// Whether Pro features may be configured, and why.
enum ProAccess: Equatable {
    enum Reason: Equatable {
        /// Built without `STORE_GATING`: every dev build and anything built
        /// from a clone. Nothing is for sale and nothing is locked.
        case ungatedBuild
        /// A store build running against the App Store sandbox: TestFlight,
        /// development and ad hoc installs, and App Review.
        case testBuild
        /// The Pro unlock was bought (or is shared through Family Sharing).
        case purchased
    }

    case unlocked(Reason)
    case locked

    var isUnlocked: Bool {
        if case .unlocked = self { return true }
        return false
    }
}

/// The whole decision, kept free of StoreKit so it can be unit tested.
enum ProAccessPolicy {

    /// - Parameters:
    ///   - gatingCompiled: the build defines `STORE_GATING`.
    ///   - isTestEnvironment: the build talks to the App Store sandbox.
    ///   - hasPurchase: a verified, unrevoked Pro transaction exists.
    ///   - forceLocked: debugging aid that makes a test build behave like a
    ///     production install, so the purchase flow can be exercised.
    static func access(gatingCompiled: Bool, isTestEnvironment: Bool, hasPurchase: Bool, forceLocked: Bool) -> ProAccess {
        guard gatingCompiled else { return .unlocked(.ungatedBuild) }
        if hasPurchase { return .unlocked(.purchased) }
        if isTestEnvironment && !forceLocked { return .unlocked(.testBuild) }
        return .locked
    }

    /// TestFlight, development and ad hoc installs keep their App Store
    /// receipt in a file named `sandboxReceipt`; App Store installs use
    /// `receipt`. The file need not exist for the name to be telling.
    static func receiptIndicatesSandbox(_ receiptURL: URL?) -> Bool {
        return receiptURL?.lastPathComponent == "sandboxReceipt"
    }

    /// The Pro unlock's product identifier: the app's bundle identifier with
    /// `.pro` appended, so a fork that sells its own unlock needs no code change.
    static func productIdentifier(bundleIdentifier: String?) -> String {
        return (bundleIdentifier ?? "") + ".pro"
    }
}
