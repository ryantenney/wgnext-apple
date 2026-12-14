// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import Foundation

/// Moving between the simple controls and the rule editor. The view model is
/// in exactly one mode at a time: `customRules` set means the rules, nil means
/// the simple fields. See DESIGN-on-demand-rules.md, Source of Truth.
extension ActivateOnDemandViewModel {

    /// The list the rule editor starts from: the custom rules, or the
    /// expansion of the simple settings, so switching to the editor loses
    /// nothing.
    var editableRules: [OnDemandRule] {
        return customRules ?? toOnDemandOption().expandedRules ?? []
    }

    /// Takes a rule list from the config text or the rule editor. A list that
    /// is exactly some preset's expansion (an empty list is `.off`) goes back
    /// to the simple fields; anything else becomes the custom rules.
    func setRules(_ rules: [OnDemandRule]) {
        guard let option = ActivateOnDemandOption(exactlyMatching: rules) else {
            customRules = rules
            return
        }
        customRules = nil
        let presetSSIDOption: ActivateOnDemandSSIDOption
        switch option {
        case .off:
            isWiFiInterfaceEnabled = false
            isNonWiFiInterfaceEnabled = false
            presetSSIDOption = .anySSID
        case .wiFiInterfaceOnly(let wiFiSSIDOption):
            isWiFiInterfaceEnabled = true
            isNonWiFiInterfaceEnabled = false
            presetSSIDOption = wiFiSSIDOption
        case .nonWiFiInterfaceOnly:
            isWiFiInterfaceEnabled = false
            isNonWiFiInterfaceEnabled = true
            presetSSIDOption = .anySSID
        case .anyInterface(let wiFiSSIDOption):
            isWiFiInterfaceEnabled = true
            isNonWiFiInterfaceEnabled = true
            presetSSIDOption = wiFiSSIDOption
        }
        switch presetSSIDOption {
        case .anySSID:
            ssidOption = .anySSID
            selectedSSIDs = []
        case .onlySpecificSSIDs(let ssids):
            ssidOption = .onlySpecificSSIDs
            selectedSSIDs = ssids
        case .exceptSpecificSSIDs(let ssids):
            ssidOption = .exceptSpecificSSIDs
            selectedSSIDs = ssids
        }
    }
}
