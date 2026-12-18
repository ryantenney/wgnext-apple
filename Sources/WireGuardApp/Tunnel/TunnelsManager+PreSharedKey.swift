// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation
import NetworkExtension

extension TunnelsManager {

    /// Sets one peer's preshared key (nil removes it) through `modify`, with
    /// the tunnel editors' on-demand handling, so rules are kept and the key's
    /// date is recorded: `created` when given (a key put back), otherwise
    /// today. See DESIGN-preshared-keys.md.
    func setPreSharedKey(_ key: PreSharedKey?, created: Date?, peer: PublicKey, of tunnel: TunnelContainer,
                         completionHandler: @escaping (TunnelsManagerError?) -> Void) {
        guard let saved = tunnel.tunnelConfiguration else {
            completionHandler(.systemErrorOnModifyTunnel(systemError: NEVPNError(.configurationReadWriteFailed)))
            return
        }
        let peers = saved.peers.map { configuration -> PeerConfiguration in
            var configuration = configuration
            if configuration.publicKey == peer {
                configuration.preSharedKey = key
                configuration.preSharedKeyCreated = created
            }
            return configuration
        }
        let updated = TunnelConfiguration(name: saved.name, interface: saved.interface, peers: peers)
        updated.onDemandRules = saved.onDemandRules
        // As in the tunnel editors' save.
        let onDemandViewModel = ActivateOnDemandViewModel(tunnel: tunnel)
        let onDemandOption = onDemandViewModel.toOnDemandOption()
        if let customRules = onDemandViewModel.customRules {
            updated.onDemandRules = customRules
        } else if updated.onDemandRules != nil {
            updated.onDemandRules = onDemandOption.expandedRules
        }
        modify(tunnel: tunnel, tunnelConfiguration: updated, onDemandOption: onDemandOption, completionHandler: completionHandler)
    }
}
