// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

extension ProFeature {
    var title: String {
        switch self {
        case .failoverGroups: return tr("proFeatureFailoverGroupsTitle")
        case .tunnelInTunnel: return tr("proFeatureTunnelInTunnelTitle")
        case .warmSpare: return tr("proFeatureWarmSpareTitle")
        }
    }

    var detail: String {
        switch self {
        case .failoverGroups: return tr("proFeatureFailoverGroupsDetail")
        case .tunnelInTunnel: return tr("proFeatureTunnelInTunnelDetail")
        case .warmSpare: return tr("proFeatureWarmSpareDetail")
        }
    }

    /// SF Symbol name, matching the icons the Add Tunnel sheet uses.
    var symbolName: String {
        switch self {
        case .failoverGroups: return "arrow.triangle.branch"
        case .tunnelInTunnel: return "square.stack.3d.up"
        case .warmSpare: return "antenna.radiowaves.left.and.right"
        }
    }
}
