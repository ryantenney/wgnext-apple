// SPDX-License-Identifier: MIT AND GPL-3.0-or-later
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.
// Portions Copyright © 2026 Ryan Tenney.

import Foundation

class ActivateOnDemandViewModel {
    enum OnDemandField {
        case onDemand
        case nonWiFiInterface
        case wiFiInterface
        case ssid

        var localizedUIString: String {
            switch self {
            case .onDemand:
                return tr("tunnelOnDemandKey")
            case .nonWiFiInterface:
                #if os(iOS)
                return tr("tunnelOnDemandCellular")
                #elseif os(macOS)
                return tr("tunnelOnDemandEthernet")
                #else
                #error("Unimplemented")
                #endif
            case .wiFiInterface: return tr("tunnelOnDemandWiFi")
            case .ssid: return tr("tunnelOnDemandSSIDsKey")
            }
        }
    }

    enum OnDemandSSIDOption {
        case anySSID
        case onlySpecificSSIDs
        case exceptSpecificSSIDs

        var localizedUIString: String {
            switch self {
            case .anySSID: return tr("tunnelOnDemandAnySSID")
            case .onlySpecificSSIDs: return tr("tunnelOnDemandOnlyTheseSSIDs")
            case .exceptSpecificSSIDs: return tr("tunnelOnDemandExceptTheseSSIDs")
            }
        }
    }

    var isNonWiFiInterfaceEnabled = false
    var isWiFiInterfaceEnabled = false
    var selectedSSIDs = [String]()
    var ssidOption: OnDemandSSIDOption = .anySSID
    /// Set when the tunnel's rules came from `[OnDemand]` sections and no
    /// preset describes them. The simple fields above are then unused, and
    /// views show the rules instead.
    var customRules: [OnDemandRule]?

    /// Rows a detail view shows for on-demand: the mode, then either the SSID
    /// row or one row per custom rule.
    var detailRowCount: Int {
        if let customRules = customRules {
            return 1 + customRules.count
        }
        return isWiFiInterfaceEnabled ? 2 : 1
    }
}

extension ActivateOnDemandViewModel {
    convenience init(from activation: OnDemandActivation) {
        self.init()
        isWiFiInterfaceEnabled = activation.isWiFiInterfaceEnabled
        isNonWiFiInterfaceEnabled = activation.isNonWiFiInterfaceEnabled
        selectedSSIDs = activation.selectedSSIDs
        switch activation.ssidOption {
        case .anySSID: ssidOption = .anySSID
        case .onlySpecificSSIDs: ssidOption = .onlySpecificSSIDs
        case .exceptSpecificSSIDs: ssidOption = .exceptSpecificSSIDs
        }
        customRules = activation.customRules
    }

    /// Carries `customRules` through, so saving a group's other settings
    /// never drops its rules.
    func toOnDemandActivation() -> OnDemandActivation {
        var activation = OnDemandActivation()
        activation.rules = customRules
        activation.isWiFiInterfaceEnabled = isWiFiInterfaceEnabled
        activation.isNonWiFiInterfaceEnabled = isNonWiFiInterfaceEnabled
        activation.selectedSSIDs = selectedSSIDs
        switch ssidOption {
        case .anySSID: activation.ssidOption = .anySSID
        case .onlySpecificSSIDs: activation.ssidOption = .onlySpecificSSIDs
        case .exceptSpecificSSIDs: activation.ssidOption = .exceptSpecificSSIDs
        }
        return activation
    }
}

extension ActivateOnDemandViewModel {
    convenience init(tunnel: TunnelContainer) {
        self.init()
        if let customRules = tunnel.customOnDemandRules {
            self.customRules = customRules
            return
        }
        switch tunnel.onDemandOption {
        case .off:
            break
        case .wiFiInterfaceOnly(let onDemandSSIDOption):
            isWiFiInterfaceEnabled = true
            (ssidOption, selectedSSIDs) = ssidViewModel(from: onDemandSSIDOption)
        case .nonWiFiInterfaceOnly:
            isNonWiFiInterfaceEnabled = true
        case .anyInterface(let onDemandSSIDOption):
            isWiFiInterfaceEnabled = true
            isNonWiFiInterfaceEnabled = true
            (ssidOption, selectedSSIDs) = ssidViewModel(from: onDemandSSIDOption)
        }
    }

    func toOnDemandOption() -> ActivateOnDemandOption {
        switch (isWiFiInterfaceEnabled, isNonWiFiInterfaceEnabled) {
        case (false, false):
            return .off
        case (false, true):
            return .nonWiFiInterfaceOnly
        case (true, false):
            return .wiFiInterfaceOnly(toSSIDOption())
        case (true, true):
            return .anyInterface(toSSIDOption())
        }
    }
}

extension ActivateOnDemandViewModel {
    func isEnabled(field: OnDemandField) -> Bool {
        switch field {
        case .nonWiFiInterface:
            return isNonWiFiInterfaceEnabled
        case .wiFiInterface:
            return isWiFiInterfaceEnabled
        default:
            return false
        }
    }

    func setEnabled(field: OnDemandField, isEnabled: Bool) {
        switch field {
        case .nonWiFiInterface:
            isNonWiFiInterfaceEnabled = isEnabled
        case .wiFiInterface:
            isWiFiInterfaceEnabled = isEnabled
        default:
            break
        }
    }
}

extension ActivateOnDemandViewModel {
    var localizedInterfaceDescription: String {
        if customRules != nil {
            return tr("tunnelOnDemandOptionCustomRules")
        }
        switch (isWiFiInterfaceEnabled, isNonWiFiInterfaceEnabled) {
        case (false, false):
            return tr("tunnelOnDemandOptionOff")
        case (true, false):
            return tr("tunnelOnDemandOptionWiFiOnly")
        case (false, true):
            #if os(iOS)
            return tr("tunnelOnDemandOptionCellularOnly")
            #elseif os(macOS)
            return tr("tunnelOnDemandOptionEthernetOnly")
            #else
            #error("Unimplemented")
            #endif
        case (true, true):
            #if os(iOS)
            return tr("tunnelOnDemandOptionWiFiOrCellular")
            #elseif os(macOS)
            return tr("tunnelOnDemandOptionWiFiOrEthernet")
            #else
            #error("Unimplemented")
            #endif
        }
    }

    var localizedSSIDDescription: String {
        guard isWiFiInterfaceEnabled else { return "" }
        switch ssidOption {
        case .anySSID: return tr("tunnelOnDemandAnySSID")
        case .onlySpecificSSIDs:
            if selectedSSIDs.count == 1 {
                return tr(format: "tunnelOnDemandOnlySSID (%d)", selectedSSIDs.count)
            } else {
                return tr(format: "tunnelOnDemandOnlySSIDs (%d)", selectedSSIDs.count)
            }
        case .exceptSpecificSSIDs:
            if selectedSSIDs.count == 1 {
                return tr(format: "tunnelOnDemandExceptSSID (%d)", selectedSSIDs.count)
            } else {
                return tr(format: "tunnelOnDemandExceptSSIDs (%d)", selectedSSIDs.count)
            }
        }
    }

    func fixSSIDOption() {
        selectedSSIDs = uniquifiedNonEmptySelectedSSIDs()
        if selectedSSIDs.isEmpty {
            ssidOption = .anySSID
        }
    }
}

private extension ActivateOnDemandViewModel {
    func ssidViewModel(from ssidOption: ActivateOnDemandSSIDOption) -> (OnDemandSSIDOption, [String]) {
        switch ssidOption {
        case .anySSID:
            return (.anySSID, [])
        case .onlySpecificSSIDs(let ssids):
            return (.onlySpecificSSIDs, ssids)
        case .exceptSpecificSSIDs(let ssids):
            return (.exceptSpecificSSIDs, ssids)
        }
    }

    func toSSIDOption() -> ActivateOnDemandSSIDOption {
        switch ssidOption {
        case .anySSID:
            return .anySSID
        case .onlySpecificSSIDs:
            let ssids = uniquifiedNonEmptySelectedSSIDs()
            return ssids.isEmpty ? .anySSID : .onlySpecificSSIDs(selectedSSIDs)
        case .exceptSpecificSSIDs:
            let ssids = uniquifiedNonEmptySelectedSSIDs()
            return ssids.isEmpty ? .anySSID : .exceptSpecificSSIDs(selectedSSIDs)
        }
    }

    func uniquifiedNonEmptySelectedSSIDs() -> [String] {
        let nonEmptySSIDs = selectedSSIDs.filter { !$0.isEmpty }
        var seenSSIDs = Set<String>()
        var uniquified = [String]()
        for ssid in nonEmptySSIDs {
            guard !seenSSIDs.contains(ssid) else { continue }
            uniquified.append(ssid)
            seenSSIDs.insert(ssid)
        }
        return uniquified
    }
}

// MARK: - Custom rule summaries

extension OnDemandRule {
    /// One line for a detail view, e.g. "Wi-Fi, SSID “Home” → Disconnect".
    var localizedSummary: String {
        var conditions = [String]()
        switch interfaceType {
        case .any:
            break
        case .wiFi:
            conditions.append(tr("tunnelOnDemandWiFi"))
        case .cellular:
            conditions.append(tr("tunnelOnDemandCellular"))
        case .ethernet:
            conditions.append(tr("tunnelOnDemandEthernet"))
        case .nonWiFi:
            #if os(iOS)
            conditions.append(tr("tunnelOnDemandCellular"))
            #else
            conditions.append(tr("tunnelOnDemandEthernet"))
            #endif
        }
        if !ssids.isEmpty {
            conditions.append(tr(format: "tunnelOnDemandRuleSSIDs (%@)", OnDemandRule.quotedNames(ssids)))
        }
        if !dnsSearchDomains.isEmpty {
            conditions.append(tr(format: "tunnelOnDemandRuleSearchDomains (%@)", dnsSearchDomains.joined(separator: ", ")))
        }
        if !dnsServers.isEmpty {
            conditions.append(tr(format: "tunnelOnDemandRuleDNSServers (%@)", dnsServers.joined(separator: ", ")))
        }
        if case .url(let url) = probe {
            conditions.append(tr(format: "tunnelOnDemandRuleProbe (%@)", url.host ?? url.absoluteString))
        }
        let condition = conditions.isEmpty ? tr("tunnelOnDemandRuleAnyNetwork") : conditions.joined(separator: ", ")
        return tr(format: "tunnelOnDemandRuleSummary (%1$@ %2$@)", condition, localizedAction)
    }

    private var localizedAction: String {
        switch action {
        case .connect:
            return tr("tunnelOnDemandRuleActionConnect")
        case .disconnect:
            return tr("tunnelOnDemandRuleActionDisconnect")
        case .ignore:
            return tr("tunnelOnDemandRuleActionIgnore")
        case .evaluateConnection:
            var parts = [String]()
            if !connectDomains.isEmpty {
                parts.append(tr(format: "tunnelOnDemandRuleConnectDomains (%@)", connectDomains.joined(separator: ", ")))
            }
            if !neverConnectDomains.isEmpty {
                parts.append(tr(format: "tunnelOnDemandRuleNeverConnectDomains (%@)", neverConnectDomains.joined(separator: ", ")))
            }
            return tr(format: "tunnelOnDemandRuleActionEvaluate (%@)", parts.joined(separator: "; "))
        }
    }

    private static func quotedNames(_ names: [String]) -> String {
        return names.map { "\u{201C}\($0)\u{201D}" }.joined(separator: ", ")
    }
}
