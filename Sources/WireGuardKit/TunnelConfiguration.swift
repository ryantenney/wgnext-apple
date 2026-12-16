// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import Foundation

public final class TunnelConfiguration {
    public var name: String?
    public var interface: InterfaceConfiguration
    public let peers: [PeerConfiguration]
    /// Rules from the config's `[OnDemand]` sections, in order. `nil` when the
    /// config has none, in which case the tunnel's on-demand rules come from the
    /// simple on-demand settings stored with the VPN configuration.
    public var onDemandRules: [OnDemandRule]?

    public init(name: String?, interface: InterfaceConfiguration, peers: [PeerConfiguration]) {
        self.interface = interface
        self.peers = peers
        self.name = name

        let peerPublicKeysArray = peers.map { $0.publicKey }
        let peerPublicKeysSet = Set<PublicKey>(peerPublicKeysArray)
        if peerPublicKeysArray.count != peerPublicKeysSet.count {
            fatalError("Two or more peers cannot have the same public key")
        }
    }
}

extension TunnelConfiguration: Equatable {
    public static func == (lhs: TunnelConfiguration, rhs: TunnelConfiguration) -> Bool {
        return lhs.name == rhs.name &&
            lhs.interface == rhs.interface &&
            Set(lhs.peers) == Set(rhs.peers) &&
            lhs.onDemandRules == rhs.onDemandRules
    }

    /// Equal apart from on-demand rules: whether a running tunnel has to be
    /// restarted for a change to take effect.
    public func isEqualIgnoringOnDemandRules(_ other: TunnelConfiguration) -> Bool {
        return name == other.name &&
            interface == other.interface &&
            Set(peers) == Set(other.peers)
    }
}
