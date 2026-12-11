// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// One row of a group editor's on-demand section.
enum GroupOnDemandRow: Equatable {
    /// A simple-mode control: `.nonWiFiInterface`, `.wiFiInterface` or `.ssid`.
    case field(ActivateOnDemandViewModel.OnDemandField)
    /// Custom rule at this index, shown read-only.
    case customRule(Int)
    /// Drops the custom rules and brings back the simple switches.
    case useSimpleSettings
    // TODO(on-demand phase 2 merge): case advancedRules ("Advanced Rules…").
}

// Fragments shared verbatim between the two group edit screens (failover,
// TiT). A common base class is deliberately not introduced yet — see the
// Tier 3 notes in the refactor plan.
extension UITableViewController {

    /// The on-demand section's rows: two interface switches plus the SSID
    /// chevron that appears while the Wi-Fi switch is on; or, for custom
    /// rules, one read-only row per rule and a button back to the switches.
    func groupOnDemandRows(viewModel: ActivateOnDemandViewModel) -> [GroupOnDemandRow] {
        var rows = [GroupOnDemandRow]()
        if let customRules = viewModel.customRules {
            rows += customRules.indices.map { GroupOnDemandRow.customRule($0) }
            rows.append(.useSimpleSettings)
        } else {
            rows += [.field(.nonWiFiInterface), .field(.wiFiInterface)]
            if viewModel.isWiFiInterfaceEnabled {
                rows.append(.field(.ssid))
            }
        }
        // TODO(on-demand phase 2 merge): append `.advancedRules` here (both
        // modes), opening OnDemandRuleListEditTableViewController(rules:onChange:)
        // seeded with `viewModel.customRules ?? preset expansion`; its onChange
        // sets `viewModel.customRules` (nil when the list matches a preset)
        // and reloads the on-demand section. The Wi-Fi switch below inserts
        // and deletes the SSID row at index 2, which stays correct as long as
        // the new row comes after it.
        return rows
    }

    func groupOnDemandCell(for tableView: UITableView, at indexPath: IndexPath,
                           viewModel: ActivateOnDemandViewModel,
                           onDemandSection: Int) -> UITableViewCell {
        switch groupOnDemandRows(viewModel: viewModel)[indexPath.row] {
        case .customRule(let index):
            let cell: TextCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = viewModel.customRules?[index].localizedSummary ?? ""
            cell.textLabel?.numberOfLines = 0
            cell.selectionStyle = .none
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
