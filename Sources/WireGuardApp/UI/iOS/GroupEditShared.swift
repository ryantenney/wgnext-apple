// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// One row of a group editor's on-demand section.
enum GroupOnDemandRow: Equatable {
    /// A simple-mode control: `.nonWiFiInterface`, `.wiFiInterface` or `.ssid`.
    case field(ActivateOnDemandViewModel.OnDemandField)
    /// Opens the rule editor (`OnDemandRuleListEditTableViewController`).
    case advancedRules
    /// Drops the custom rules and brings back the simple switches.
    case useSimpleSettings
}

// Fragments shared verbatim between the two group edit screens (failover,
// TiT). A common base class is deliberately not introduced yet — see the
// Tier 3 notes in the refactor plan.
extension UITableViewController {

    /// The on-demand section's rows, laid out as in the tunnel editor: two
    /// interface switches, the SSID chevron while the Wi-Fi switch is on, then
    /// "Advanced Rules…"; or, for custom rules, only "Advanced Rules…" and a
    /// button back to the switches. The Wi-Fi switch inserts and deletes the
    /// SSID row at index 2, so nothing may come before it.
    func groupOnDemandRows(viewModel: ActivateOnDemandViewModel) -> [GroupOnDemandRow] {
        if viewModel.customRules != nil {
            return [.advancedRules, .useSimpleSettings]
        }
        var rows: [GroupOnDemandRow] = [.field(.nonWiFiInterface), .field(.wiFiInterface)]
        if viewModel.isWiFiInterfaceEnabled {
            rows.append(.field(.ssid))
        }
        rows.append(.advancedRules)
        return rows
    }

    /// Pushes the rule editor, seeded with the custom rules or the simple
    /// settings' expansion. Each change goes through `setRules`, so a list that
    /// is exactly a preset brings the switches back.
    func showGroupOnDemandRuleEditor(viewModel: ActivateOnDemandViewModel, onDemandSection: Int) {
        let rulesVC = OnDemandRuleListEditTableViewController(rules: viewModel.editableRules) { [weak self] rules in
            viewModel.setRules(rules)
            self?.tableView.reloadSections(IndexSet(integer: onDemandSection), with: .none)
        }
        navigationController?.pushViewController(rulesVC, animated: true)
    }

    func groupOnDemandCell(for tableView: UITableView, at indexPath: IndexPath,
                           viewModel: ActivateOnDemandViewModel,
                           onDemandSection: Int) -> UITableViewCell {
        switch groupOnDemandRows(viewModel: viewModel)[indexPath.row] {
        case .advancedRules:
            let cell: ChevronCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = tr("tunnelOnDemandAdvancedRules")
            if let customRules = viewModel.customRules {
                cell.detailMessage = customRules.count == 1 ?
                    tr(format: "tunnelOnDemandRuleCount (%d)", customRules.count) : tr(format: "tunnelOnDemandRuleCounts (%d)", customRules.count)
            } else {
                cell.detailMessage = ""
            }
            return cell
        case .useSimpleSettings:
            let cell: ButtonCell = tableView.dequeueReusableCell(for: indexPath)
            cell.buttonText = tr("tunnelOnDemandUseSimpleSettings")
            cell.hasDestructiveAction = true
            cell.onTapped = { [weak tableView] in
                viewModel.customRules = nil
                tableView?.reloadSections(IndexSet(integer: onDemandSection), with: .fade)
            }
            return cell
        case .field(let field) where field == .ssid:
            let cell: ChevronCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = field.localizedUIString
            cell.detailMessage = viewModel.localizedSSIDDescription
            return cell
        case .field(let field):
            let cell: SwitchCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = field.localizedUIString
            cell.isOn = viewModel.isEnabled(field: field)
            cell.onSwitchToggled = { isOn in
                viewModel.setEnabled(field: field, isEnabled: isOn)
                let ssidIndexPath = IndexPath(row: 2, section: onDemandSection)
                if field == .wiFiInterface {
                    if isOn {
                        tableView.insertRows(at: [ssidIndexPath], with: .fade)
                    } else {
                        tableView.deleteRows(at: [ssidIndexPath], with: .fade)
                    }
                }
            }
            return cell
        }
    }

    /// Footer for the on-demand section: where custom rules come from, and a
    /// note when members' own `[OnDemand]` sections are ignored in the group.
    func groupOnDemandFooter(viewModel: ActivateOnDemandViewModel, memberNamesWithRules: [String]) -> String? {
        var parts = [String]()
        if viewModel.customRules != nil {
            parts.append(tr("groupOnDemandCustomRulesFooter"))
        }
        if !memberNamesWithRules.isEmpty {
            parts.append(tr(format: "groupOnDemandMemberRulesIgnored (%@)", memberNamesWithRules.joined(separator: ", ")))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// The delete confirmation alert; the caller supplies the kind-specific
    /// title and the removal action.
    func confirmGroupDelete(groupName: String, title: String, onConfirm: @escaping () -> Void) {
        let alert = UIAlertController(
            title: title,
            message: tr(format: "failoverGroupDeleteConfirmation (%@)", groupName),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: tr("actionDelete"), style: .destructive) { _ in
            onConfirm()
        })
        alert.addAction(UIAlertAction(title: tr("actionCancel"), style: .cancel))
        present(alert, animated: true)
    }
}
