// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

// WGnext Pro, at save time. Every save of a group or of warm spare settings
// asks here before writing anything, so a screen or import that forgets to
// ask first still cannot create or change a Pro feature. Screens keep their
// own `requirePro` checks only to show the upgrade sheet early.
//
// Never call this from removal, activation, on-demand switching, the member
// refresh or the network extension: configurations that already exist must
// keep working without Pro. See `DESIGN-pro-unlock.md`.
extension TunnelsManager {

    /// `.proFeatureLocked` when `change` needs Pro and this install does not
    /// have it, otherwise nil.
    func proLockedError(for change: ProChange) -> TunnelsManagerError? {
        guard let feature = ProAccessPolicy.lockedFeature(for: change, access: ProEntitlement.shared.access) else {
            return nil
        }
        wg_log(.info, message: "Pro: refused to save \(change): \(feature.rawValue) is locked")
        return .proFeatureLocked(feature: feature)
    }
}

extension TunnelGroupKind {
    /// The Pro feature a group of this kind belongs to.
    var proFeature: ProFeature {
        switch self {
        case .failover: return .failoverGroups
        case .tunnelInTunnel: return .tunnelInTunnel
        }
    }
}
