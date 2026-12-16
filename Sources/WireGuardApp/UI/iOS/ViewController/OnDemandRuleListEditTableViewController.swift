// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// An ordered list of on-demand rules: add, delete, drag to reorder (Edit),
/// and tap a rule to edit it in `OnDemandRuleEditTableViewController`.
///
/// It knows nothing about where the rules are kept. It starts from `rules`
/// and hands the whole list to `onChange` after every change, so tunnel and
/// group editors can all push it. An empty list means no rules (on-demand
/// off). See DESIGN-on-demand-rules.md, UI.
class OnDemandRuleListEditTableViewController: UITableViewController {

    private enum Section: Int, CaseIterable {
        case rules
        case addRule
    }

    /// This platform's non-Wi-Fi interface, for the rule list checks.
    private static let platformNonWiFi = OnDemandRule.InterfaceType.cellular

    private var rules: [OnDemandRule]
    private let onChange: ([OnDemandRule]) -> Void

    init(rules: [OnDemandRule], onChange: @escaping ([OnDemandRule]) -> Void) {
        self.rules = rules
        self.onChange = onChange
        super.init(style: .grouped)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = tr("tunnelOnDemandRuleListViewTitle")
        navigationItem.rightBarButtonItem = editButtonItem

        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.allowsSelectionDuringEditing = true

        tableView.register(SubtitleCell.self)
        tableView.register(ButtonCell.self)
    }

    private func rulesDidChange() {
        tableView.reloadData()
        onChange(rules)
    }

    private func addRuleTapped() {
        let newRule = OnDemandRule(action: .connect, interfaceType: .wiFi)
        let editor = OnDemandRuleEditTableViewController(rule: newRule, isNewRule: true) { [weak self] rule in
            guard let self = self else { return }
            // Ahead of a final rule for any network, where it can still match.
            let index = self.rules.last?.isCatchAll == true ? self.rules.count - 1 : self.rules.count
            self.rules.insert(rule, at: index)
            self.rulesDidChange()
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    private func editRule(at index: Int) {
        let editor = OnDemandRuleEditTableViewController(rule: rules[index], isNewRule: false) { [weak self] rule in
            guard let self = self, index < self.rules.count else { return }
            self.rules[index] = rule
            self.rulesDidChange()
        }
        navigationController?.pushViewController(editor, animated: true)
    }

    /// Warnings and notes shown under a rule's summary.
    private func notes(forRuleAt index: Int, unreachableIndices: Set<Int>) -> (text: String, isWarning: Bool) {
        let rule = rules[index]
        var warnings = [String]()
        if rule.interfaceType == .ethernet {
            // Dropped when applied on iOS (OnDemandRule.platformInterfaceType).
            warnings.append(tr(format: "tunnelOnDemandRuleWarningUnsupportedInterface (%@)", tr("tunnelOnDemandEthernet")))
        }
        if unreachableIndices.contains(index) {
            warnings.append(tr("tunnelOnDemandRuleWarningUnreachable"))
        }
        if !warnings.isEmpty {
            return (warnings.joined(separator: "\n"), true)
        }
        if rule.action == .evaluateConnection {
            return (tr("tunnelOnDemandRuleReadOnlyNote"), false)
        }
        return ("", false)
    }
}

// MARK: UITableViewDataSource

extension OnDemandRuleListEditTableViewController {
    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .rules:
            return rules.count
        case .addRule:
            return 1
        case nil:
            return 0
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return Section(rawValue: section) == .rules ? tr("tunnelOnDemandRuleListSectionTitle") : nil
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section) == .rules else { return nil }
        if rules.isEmpty {
            return tr("tunnelOnDemandRuleListEmptyFooter")
        }
        var footer = tr("tunnelOnDemandRuleListFooter")
        if !OnDemandRule.coversEveryNetwork(rules, platformNonWiFi: OnDemandRuleListEditTableViewController.platformNonWiFi) {
            // What the system does when no rule matches is not confirmed
            // (DESIGN-on-demand-rules.md, open question 1).
            footer += "\n\n" + tr("tunnelOnDemandRuleListNoCatchAllFooter")
        }
        return footer
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if Section(rawValue: indexPath.section) == .addRule {
            let cell: ButtonCell = tableView.dequeueReusableCell(for: indexPath)
            cell.buttonText = tr("tunnelOnDemandRuleListAddRule")
            cell.onTapped = { [weak self] in
                self?.addRuleTapped()
            }
            return cell
        }
        let unreachableIndices = Set(OnDemandRule.unreachableRuleIndices(in: rules, platformNonWiFi: OnDemandRuleListEditTableViewController.platformNonWiFi))
        let notes = self.notes(forRuleAt: indexPath.row, unreachableIndices: unreachableIndices)
        let cell: SubtitleCell = tableView.dequeueReusableCell(for: indexPath)
        cell.message = rules[indexPath.row].localizedSummary
        cell.detailMessage = notes.text
        cell.detailColor = notes.isWarning ? .systemOrange : .secondaryLabel
        cell.accessoryType = .disclosureIndicator
        cell.editingAccessoryType = .disclosureIndicator
        return cell
    }
}

// MARK: UITableViewDelegate

extension OnDemandRuleListEditTableViewController {
    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        return Section(rawValue: indexPath.section) == .rules ? indexPath : nil
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .rules else { return }
        editRule(at: indexPath.row)
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return Section(rawValue: indexPath.section) == .rules
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        return Section(rawValue: indexPath.section) == .rules ? .delete : .none
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, Section(rawValue: indexPath.section) == .rules else { return }
        rules.remove(at: indexPath.row)
        onChange(rules)
        tableView.performBatchUpdates({
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }, completion: { _ in
            // Warnings and the footer depend on the whole list.
            tableView.reloadSections(IndexSet(integer: Section.rules.rawValue), with: .none)
        })
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        return Section(rawValue: indexPath.section) == .rules
    }

    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath, toProposedIndexPath proposedDestinationIndexPath: IndexPath) -> IndexPath {
        guard proposedDestinationIndexPath.section == Section.rules.rawValue else {
            return IndexPath(row: rules.count - 1, section: Section.rules.rawValue)
        }
        return proposedDestinationIndexPath
    }

    override func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        let rule = rules.remove(at: sourceIndexPath.row)
        rules.insert(rule, at: destinationIndexPath.row)
        onChange(rules)
        // Warnings depend on the order. Reloading inside moveRowAt duplicates
        // rows, so wait until the move has finished.
        DispatchQueue.main.async {
            tableView.reloadData()
        }
    }
}
