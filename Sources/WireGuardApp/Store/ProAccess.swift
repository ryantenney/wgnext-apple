// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// The features that the App Store build sells as "WGnext Pro".
///
/// Only creating and changing these is gated, and only in the app. The network
/// extension runs whatever configuration it is handed, so a group or warm spare
/// that already exists keeps working without Pro. See `DESIGN-pro-unlock.md`,
/// and `ProChange` for what counts as a change.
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

    // MARK: - Saving

    /// The feature that must be unlocked before `change` may be saved, or nil
    /// when saving it never needs Pro.
    static func featureRequired(for change: ProChange) -> ProFeature? {
        switch change {
        case .createGroup(let feature), .changeGroup(let feature):
            return feature
        case .settings(let feature, let isUnchanged, let turnsOff):
            return isUnchanged || turnsOff ? nil : feature
        }
    }

    /// The feature `change` is waiting on under `access`, or nil when it may
    /// be saved.
    static func lockedFeature(for change: ProChange, access: ProAccess) -> ProFeature? {
        return access.isUnlocked ? nil : featureRequired(for: change)
    }
}

/// A save that may touch a Pro feature. `TunnelsManager` describes each save
/// of a group or of warm spare as one of these and asks `ProAccessPolicy`
/// before writing anything, whichever screen or import started it.
///
/// Removing a group, switching it on or off, and the refresh that follows a
/// member edit are not changes in this sense and never ask.
enum ProChange: Equatable {
    /// A new failover or tunnel-in-tunnel group.
    case createGroup(ProFeature)
    /// Any edit to an existing group: name, members, settings or on-demand.
    /// Treated as a change even when nothing differs, since the stored form
    /// cannot be compared reliably.
    case changeGroup(ProFeature)
    /// New settings for a feature. Saving the same settings again, or
    /// settings that turn the feature off, never needs Pro.
    case settings(ProFeature, isUnchanged: Bool, turnsOff: Bool)

    /// Settings going from `old` (nil when none were stored) to `new` (nil
    /// to remove them). `isOn` says whether a value leaves the feature on.
    static func settings<Value: Equatable>(_ feature: ProFeature, from old: Value?, to new: Value?,
                                           isOn: (Value) -> Bool = { _ in true }) -> ProChange {
        let turnsOff = new.map { !isOn($0) } ?? true
        return .settings(feature, isUnchanged: old == new, turnsOff: turnsOff)
    }
}
