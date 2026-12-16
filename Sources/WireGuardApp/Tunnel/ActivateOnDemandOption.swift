// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import NetworkExtension

enum ActivateOnDemandOption: Equatable {
    case off
    case wiFiInterfaceOnly(ActivateOnDemandSSIDOption)
    case nonWiFiInterfaceOnly
    case anyInterface(ActivateOnDemandSSIDOption)
}

enum ActivateOnDemandSSIDOption: Equatable {
    case anySSID
    case onlySpecificSSIDs([String])
    case exceptSpecificSSIDs([String])
}

/// The simple on-demand settings are presets over `OnDemandRule`: each one
/// expands to a fixed rule list, and a rule list that equals some preset's
/// expansion is shown with the simple controls. Anything else is a custom
/// rule list (see DESIGN-on-demand-rules.md).
extension ActivateOnDemandOption {

    /// The rules this preset stands for; nil for `.off`.
    var expandedRules: [OnDemandRule]? {
        switch self {
        case .off:
            return nil
        case .wiFiInterfaceOnly(let ssidOption):
            return ssidRules(ssidOption) + [OnDemandRule(action: .disconnect, interfaceType: .nonWiFi)]
        case .nonWiFiInterfaceOnly:
            return [OnDemandRule(action: .connect, interfaceType: .nonWiFi),
                    OnDemandRule(action: .disconnect, interfaceType: .wiFi)]
        case .anyInterface(.anySSID):
            return [OnDemandRule(action: .connect)]
        case .anyInterface(let ssidOption):
            return ssidRules(ssidOption) + [OnDemandRule(action: .connect, interfaceType: .nonWiFi)]
        }
    }

    private func ssidRules(_ option: ActivateOnDemandSSIDOption) -> [OnDemandRule] {
        switch option {
        case .anySSID:
            return [OnDemandRule(action: .connect, interfaceType: .wiFi)]
        case .onlySpecificSSIDs(let ssids):
            assert(!ssids.isEmpty)
            return [OnDemandRule(action: .connect, interfaceType: .wiFi, ssids: ssids),
                    OnDemandRule(action: .disconnect, interfaceType: .wiFi)]
        case .exceptSpecificSSIDs(let ssids):
            return [OnDemandRule(action: .disconnect, interfaceType: .wiFi, ssids: ssids),
                    OnDemandRule(action: .connect, interfaceType: .wiFi)]
        }
    }

    /// The preset whose expansion equals `rules`, or nil when the rules are
    /// custom. An empty list is `.off`.
    init?(rules: [OnDemandRule]) {
        guard !rules.isEmpty else {
            self = .off
            return
        }
        let normalized = rules.map { $0.normalizedForPresetMatching }
        var candidates: [ActivateOnDemandOption] = [.anyInterface(.anySSID), .wiFiInterfaceOnly(.anySSID), .nonWiFiInterfaceOnly]
        if let ssids = rules.first(where: { !$0.ssids.isEmpty })?.ssids {
            candidates += [.anyInterface(.onlySpecificSSIDs(ssids)), .anyInterface(.exceptSpecificSSIDs(ssids)),
                           .wiFiInterfaceOnly(.onlySpecificSSIDs(ssids)), .wiFiInterfaceOnly(.exceptSpecificSSIDs(ssids))]
        }
        guard let match = candidates.first(where: { candidate in
            candidate.expandedRules?.map { $0.normalizedForPresetMatching } == normalized
        }) else { return nil }
        self = match
    }

    /// The preset whose expansion is exactly `rules`, or nil. Unlike
    /// `init?(rules:)` this does not treat `Cellular` as `NonWiFi` or a
    /// Connect rule's `ProbeURL = none` as the automatic probe, so going
    /// back to simple mode never changes a rule that was written out. Use it
    /// for rules from the config text or a rule editor; `init?(rules:)` is
    /// for reading the system's copy back.
    init?(exactlyMatching rules: [OnDemandRule]) {
        guard let option = ActivateOnDemandOption(rules: rules), (option.expandedRules ?? []) == rules else { return nil }
        self = option
    }

    func apply(on tunnelProviderManager: NETunnelProviderManager) {
        OnDemandRule.apply(expandedRules, on: tunnelProviderManager)
    }

    /// The preset the manager's rules match, or `.off` when it has none or
    /// they are custom (`TunnelContainer.customOnDemandRules`).
    init(from tunnelProviderManager: NETunnelProviderManager) {
        let rules = (tunnelProviderManager.onDemandRules ?? []).compactMap { OnDemandRule(systemRule: $0) }
        self = ActivateOnDemandOption(rules: rules) ?? .off
    }
}
