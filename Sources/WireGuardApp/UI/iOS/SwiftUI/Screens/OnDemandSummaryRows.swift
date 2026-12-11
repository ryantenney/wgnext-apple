// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import SwiftUI

/// The read-only on-demand rows shared by the tunnel and group detail
/// screens: the mode, then either the SSID row or one row per custom rule.
/// Callers put it in a `GroupedCard`, optionally followed by more rows.
struct OnDemandSummaryRows: View {
    let model: ActivateOnDemandViewModel
    @EnvironmentObject var router: AppRouter

    var body: some View {
        KeyValueRow(key: tr("tunnelOnDemandKey"), value: model.localizedInterfaceDescription, monoValue: false)
        if let customRules = model.customRules {
            ForEach(Array(customRules.enumerated()), id: \.offset) { index, rule in
                RowDivider()
                KeyValueRow(key: tr(format: "tunnelOnDemandRuleKey (%d)", index + 1), value: rule.localizedSummary, monoValue: false)
            }
        } else if model.isWiFiInterfaceEnabled {
            RowDivider()
            if model.ssidOption == .anySSID {
                KeyValueRow(key: tr("tunnelOnDemandSSIDsKey"), value: model.ssidOption.localizedUIString, monoValue: false)
            } else {
                DisclosureRow(title: tr("tunnelOnDemandSSIDsKey"), value: model.localizedSSIDDescription) {
                    router.showSSIDDetail(title: model.ssidOption.localizedUIString, ssids: model.selectedSSIDs)
                }
            }
        }
    }
}

/// A group's on-demand section (failover and tunnel-in-tunnel screens).
/// Groups have no warm spare, so unlike the tunnel screen it is only the
/// summary rows.
struct GroupOnDemandSection: View {
    @ObservedObject var node: TunnelNode

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: tr("tunnelSectionTitleOnDemand"))
            GroupedCard {
                // Rebuilt on every body evaluation, like the tunnel screen's,
                // so it follows edits made elsewhere.
                OnDemandSummaryRows(model: ActivateOnDemandViewModel(tunnel: node.container))
            }
        }
    }
}
