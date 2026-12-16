// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright © 2026 Ryan Tenney.

import UIKit

/// Edits one on-demand rule: action, interface, SSIDs, DNS search domains,
/// DNS servers and probe URL. Pushed by `OnDemandRuleListEditTableViewController`.
/// Save checks the values with `OnDemandRule`'s own validators and hands the
/// rule back; Back discards the changes.
///
/// `EvaluateConnection` is not offered (DESIGN-on-demand-rules.md, phase 4).
/// A rule of that kind from the config text is shown read-only, so its
/// per-domain settings are never lost by editing the rest.
class OnDemandRuleEditTableViewController: UITableViewController {

    private enum ListField {
        case ssids
        case searchDomains
        case dnsServers
    }

    private enum Section: Equatable {
        case action
        case interface
        case list(ListField)
        case probe
        case details
    }

    private enum InterfaceChoice {
        case any
        case wiFi
        case cellular
        case ethernet
    }

    private enum ProbeChoice {
        case automatic
        case none
        case custom
    }

    private enum ProbeRow {
        case choice(ProbeChoice)
        case url
    }

    private enum ListRow {
        case item(Int)
        case addConnectedSSID(String)
        case addNew
    }

    private enum Validation {
        case valid(OnDemandRule)
        case invalid(String)
    }

    private static let editableActions: [OnDemandRule.Action] = [.connect, .disconnect, .ignore]

    private let originalRule: OnDemandRule
    private let isNewRule: Bool
    private let isReadOnly: Bool
    private let onSave: (OnDemandRule) -> Void

    private var action: OnDemandRule.Action
    private var interfaceType: OnDemandRule.InterfaceType
    private var ssids: [String]
    private var searchDomains: [String]
    private var dnsServers: [String]
    private var probeChoice: ProbeChoice
    private var probeURLText: String
    private var connectedSSID: String?
    /// Set by a Save that failed validation; from then on invalid values are red.
    private var isShowingValidation = false
    private var sections = [Section]()

    init(rule: OnDemandRule, isNewRule: Bool, onSave: @escaping (OnDemandRule) -> Void) {
        originalRule = rule
        self.isNewRule = isNewRule
        isReadOnly = rule.action == .evaluateConnection
        self.onSave = onSave
        action = rule.action
        interfaceType = rule.interfaceType
        ssids = rule.ssids
        searchDomains = rule.dnsSearchDomains
        dnsServers = rule.dnsServers
        switch rule.probe {
        case .automatic:
            probeChoice = .automatic
            probeURLText = ""
        case .none:
            probeChoice = .none
            probeURLText = ""
        case .url(let url):
            probeChoice = .custom
            probeURLText = url.absoluteString
        }
        super.init(style: .grouped)
        loadSections()

        if !isReadOnly {
            SSIDOptionEditTableViewController.fetchConnectedSSID { [weak self] ssid in
                DispatchQueue.main.async {
                    self?.connectedSSIDFetched(ssid)
                }
            }
        }
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if isReadOnly {
            title = tr("tunnelOnDemandRuleViewTitle")
        } else {
            title = isNewRule ? tr("tunnelOnDemandRuleNewViewTitle") : tr("tunnelOnDemandRuleEditViewTitle")
            navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .save, target: self, action: #selector(saveTapped))
        }

        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension

        tableView.register(CheckmarkCell.self)
        tableView.register(EditableTextCell.self)
        tableView.register(TextCell.self)
        tableView.register(SubtitleCell.self)
        // Editing mode gives the list sections their delete and add controls,
        // as in SSIDOptionEditTableViewController.
        tableView.isEditing = !isReadOnly
        tableView.allowsSelectionDuringEditing = true
        tableView.keyboardDismissMode = .onDrag
    }

    private func loadSections() {
        guard !isReadOnly else {
            sections = [.details]
            return
        }
        sections = [.action, .interface]
        if showsSSIDs {
            sections.append(.list(.ssids))
        }
        sections += [.list(.searchDomains), .list(.dnsServers), .probe]
    }

    /// SSIDs only match on Wi-Fi. The section stays while it has entries,
    /// so switching the interface never drops them unseen.
    private var showsSSIDs: Bool {
        return interfaceType == .any || interfaceType == .wiFi || !ssids.isEmpty
    }

    @objc private func saveTapped() {
        view.endEditing(true)
        switch validate() {
        case .invalid(let message):
            isShowingValidation = true
            tableView.reloadData() // Show the invalid values in red
            ErrorPresenter.showErrorAlert(title: tr("tunnelOnDemandRuleAlertInvalidTitle"), message: message, from: self)
        case .valid(let rule):
            onSave(rule)
            navigationController?.popViewController(animated: true)
        }
    }

    private func connectedSSIDFetched(_ ssid: String?) {
        connectedSSID = ssid
        guard isViewLoaded, let section = sections.firstIndex(of: .list(.ssids)) else { return }
        let shownRowCount = tableView.numberOfRows(inSection: section)
        let rowCount = listRows(for: .ssids).count
        let indexPath = IndexPath(row: ssids.count, section: section)
        if rowCount > shownRowCount {
            tableView.insertRows(at: [indexPath], with: .automatic)
        } else if rowCount < shownRowCount {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        }
    }
}

// MARK: - Values and validation

extension OnDemandRuleEditTableViewController {

    private func items(_ field: ListField) -> [String] {
        switch field {
        case .ssids: return ssids
        case .searchDomains: return searchDomains
        case .dnsServers: return dnsServers
        }
    }

    private func setItems(_ items: [String], for field: ListField) {
        switch field {
        case .ssids: ssids = items
        case .searchDomains: searchDomains = items
        case .dnsServers: dnsServers = items
        }
    }

    /// The values to save: empty entries dropped, duplicates removed. SSIDs
    /// are kept exactly as typed, since spaces at either end are part of the
    /// name; domains and addresses are trimmed.
    private func cleanedItems(_ field: ListField) -> [String] {
        var seen = Set<String>()
        var cleaned = [String]()
        for item in items(field) {
            let value = field == .ssids ? item : item.trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !seen.contains(value) else { continue }
            seen.insert(value)
            cleaned.append(value)
        }
        return cleaned
    }

    private func isValid(_ item: String, in field: ListField) -> Bool {
        let value = item.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return true } // Dropped on save
        switch field {
        case .ssids: return true
        case .searchDomains: return OnDemandRule.isPlausibleDomain(value)
        case .dnsServers: return OnDemandRule.isIPAddress(value)
        }
    }

    private var trimmedProbeURLText: String {
        return probeURLText.trimmingCharacters(in: .whitespaces)
    }

    private func textColor(isValid: Bool) -> UIColor {
        return isShowingValidation && !isValid ? .systemRed : .label
    }

    private func validate() -> Validation {
        let domains = cleanedItems(.searchDomains)
        if let invalid = domains.first(where: { !OnDemandRule.isPlausibleDomain($0) }) {
            return .invalid(tr(format: "tunnelOnDemandRuleAlertInvalidSearchDomain (%@)", invalid))
        }
        let servers = cleanedItems(.dnsServers)
        if let invalid = servers.first(where: { !OnDemandRule.isIPAddress($0) }) {
            return .invalid(tr(format: "onDemandParseErrorInvalidDNSServer (%@)", invalid))
        }
        let probe: OnDemandRule.Probe
        switch probeChoice {
        case .automatic:
            probe = .automatic
        case .none:
            probe = .none
        case .custom:
            guard !trimmedProbeURLText.isEmpty else { return .invalid(tr("tunnelOnDemandRuleAlertProbeURLEmpty")) }
            guard let url = OnDemandRule.probeURL(trimmedProbeURLText) else {
                return .invalid(tr(format: "onDemandParseErrorInvalidProbeURL (%@)", trimmedProbeURLText))
            }
            probe = .url(url)
        }
        var rule = originalRule
        rule.action = action
        rule.interfaceType = interfaceType
        rule.ssids = cleanedItems(.ssids)
        rule.dnsSearchDomains = domains
        rule.dnsServers = servers
        rule.probe = probe
        return .valid(rule)
    }
}

// MARK: - Rows

extension OnDemandRuleEditTableViewController {

    private var interfaceChoices: [InterfaceChoice] {
        // Ethernet is offered only to a rule that already has it (from a
        // config written for macOS), so it can be kept as it is.
        return originalRule.interfaceType == .ethernet ? [.any, .wiFi, .cellular, .ethernet] : [.any, .wiFi, .cellular]
    }

    private var interfaceChoice: InterfaceChoice {
        switch interfaceType {
        case .any: return .any
        case .wiFi: return .wiFi
        case .cellular, .nonWiFi: return .cellular
        case .ethernet: return .ethernet
        }
    }

    private var probeRows: [ProbeRow] {
        var rows: [ProbeRow] = [.choice(.automatic), .choice(.none), .choice(.custom)]
        if probeChoice == .custom {
            rows.append(.url)
        }
        return rows
    }

    private func addRows(for field: ListField) -> [ListRow] {
        var rows = [ListRow]()
        if field == .ssids, let connectedSSID = connectedSSID, !ssids.contains(connectedSSID) {
            rows.append(.addConnectedSSID(connectedSSID))
        }
        rows.append(.addNew)
        return rows
    }

    private func listRows(for field: ListField) -> [ListRow] {
        return items(field).indices.map { ListRow.item($0) } + addRows(for: field)
    }

    /// Key and value pairs for a read-only rule.
    private var detailRows: [(key: String, value: String)] {
        let rule = originalRule
        var rows = [(key: String, value: String)]()
        rows.append((tr("tunnelOnDemandRuleSectionAction"), tr("tunnelOnDemandRuleActionPerDomain")))
        rows.append((tr("tunnelOnDemandRuleSectionInterface"), OnDemandRuleEditTableViewController.interfaceName(rule.interfaceType)))
        let lists: [(String, [String])] = [
            (tr("tunnelOnDemandSSIDsKey"), rule.ssids),
            (tr("tunnelOnDemandRuleSectionSearchDomains"), rule.dnsSearchDomains),
            (tr("tunnelOnDemandRuleSectionDNSServers"), rule.dnsServers)
        ]
        for (key, values) in lists where !values.isEmpty {
            rows.append((key, values.joined(separator: ", ")))
        }
        switch rule.probe {
        case .automatic:
            rows.append((tr("tunnelOnDemandRuleSectionProbe"), tr("tunnelOnDemandRuleProbeAutomatic")))
        case .none:
            rows.append((tr("tunnelOnDemandRuleSectionProbe"), tr("tunnelOnDemandRuleProbeNone")))
        case .url(let url):
            rows.append((tr("tunnelOnDemandRuleSectionProbe"), url.absoluteString))
        }
        let domainLists: [(String, [String])] = [
            (tr("tunnelOnDemandRuleFieldConnectDomains"), rule.connectDomains),
            (tr("tunnelOnDemandRuleFieldNeverConnectDomains"), rule.neverConnectDomains),
            (tr("tunnelOnDemandRuleFieldDomainDNSServers"), rule.domainDNSServers)
        ]
        for (key, values) in domainLists where !values.isEmpty {
            rows.append((key, values.joined(separator: ", ")))
        }
        if let url = rule.domainProbeURL {
            rows.append((tr("tunnelOnDemandRuleFieldDomainProbeURL"), url.absoluteString))
        }
        return rows
    }

    private static func interfaceName(_ interfaceType: OnDemandRule.InterfaceType) -> String {
        switch interfaceType {
        case .any: return tr("tunnelOnDemandRuleInterfaceAny")
        case .wiFi: return tr("tunnelOnDemandWiFi")
        case .cellular, .nonWiFi: return tr("tunnelOnDemandCellular")
        case .ethernet: return tr("tunnelOnDemandEthernet")
        }
    }

    private static func actionName(_ action: OnDemandRule.Action) -> String {
        switch action {
        case .connect: return tr("tunnelOnDemandRuleActionConnect")
        case .disconnect: return tr("tunnelOnDemandRuleActionDisconnect")
        case .ignore: return tr("tunnelOnDemandRuleActionIgnore")
        case .evaluateConnection: return tr("tunnelOnDemandRuleActionPerDomain")
        }
    }
}

// MARK: UITableViewDataSource

extension OnDemandRuleEditTableViewController {
    override func numberOfSections(in tableView: UITableView) -> Int {
        return sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sections[section] {
        case .action:
            return OnDemandRuleEditTableViewController.editableActions.count
        case .interface:
            return interfaceChoices.count
        case .list(let field):
            return listRows(for: field).count
        case .probe:
            return probeRows.count
        case .details:
            return detailRows.count
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch sections[section] {
        case .action:
            return tr("tunnelOnDemandRuleSectionAction")
        case .interface:
            return tr("tunnelOnDemandRuleSectionInterface")
        case .list(.ssids):
            return tr("tunnelOnDemandSSIDsKey")
        case .list(.searchDomains):
            return tr("tunnelOnDemandRuleSectionSearchDomains")
        case .list(.dnsServers):
            return tr("tunnelOnDemandRuleSectionDNSServers")
        case .probe:
            return tr("tunnelOnDemandRuleSectionProbe")
        case .details:
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch sections[section] {
        case .action:
            switch action {
            case .connect: return tr("tunnelOnDemandRuleActionConnectFooter")
            case .disconnect: return tr("tunnelOnDemandRuleActionDisconnectFooter")
            case .ignore: return tr("tunnelOnDemandRuleActionIgnoreFooter")
            case .evaluateConnection: return nil
            }
        case .interface:
            switch interfaceType {
            case .nonWiFi: return tr("tunnelOnDemandRuleInterfaceNonWiFiFooter")
            case .cellular: return tr("tunnelOnDemandRuleInterfaceCellularFooter")
            case .ethernet: return tr("tunnelOnDemandRuleInterfaceEthernetFooter")
            case .any, .wiFi: return nil
            }
        case .list(.ssids):
            let isWiFi = interfaceType == .any || interfaceType == .wiFi
            return isWiFi ? tr("tunnelOnDemandRuleSSIDsFooter") : tr("tunnelOnDemandRuleSSIDsNotWiFiFooter")
        case .list(.searchDomains):
            return tr("tunnelOnDemandRuleSearchDomainsFooter")
        case .list(.dnsServers):
            return tr("tunnelOnDemandRuleDNSServersFooter")
        case .probe:
            switch probeChoice {
            case .automatic:
                return action == .connect ? tr("tunnelOnDemandRuleProbeAutomaticConnectFooter") : tr("tunnelOnDemandRuleProbeAutomaticFooter")
            case .none:
                return action == .connect ? tr("tunnelOnDemandRuleProbeNoneConnectFooter") : tr("tunnelOnDemandRuleProbeNoneFooter")
            case .custom:
                return tr("tunnelOnDemandRuleProbeCustomFooter")
            }
        case .details:
            return tr("tunnelOnDemandRuleReadOnlyFooter")
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch sections[indexPath.section] {
        case .action:
            let rowAction = OnDemandRuleEditTableViewController.editableActions[indexPath.row]
            return checkmarkCell(for: tableView, at: indexPath,
                                 message: OnDemandRuleEditTableViewController.actionName(rowAction),
                                 isChecked: rowAction == action)
        case .interface:
            let choice = interfaceChoices[indexPath.row]
            let message: String
            switch choice {
            case .any: message = tr("tunnelOnDemandRuleInterfaceAny")
            case .wiFi: message = tr("tunnelOnDemandWiFi")
            case .cellular: message = tr("tunnelOnDemandCellular")
            case .ethernet: message = tr("tunnelOnDemandEthernet")
            }
            return checkmarkCell(for: tableView, at: indexPath, message: message, isChecked: choice == interfaceChoice)
        case .list(let field):
            return listCell(for: tableView, at: indexPath, field: field)
        case .probe:
            return probeCell(for: tableView, at: indexPath)
        case .details:
            let row = detailRows[indexPath.row]
            let cell: SubtitleCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = row.key
            cell.detailMessage = row.value
            cell.selectionStyle = .none
            return cell
        }
    }

    private func checkmarkCell(for tableView: UITableView, at indexPath: IndexPath, message: String, isChecked: Bool) -> UITableViewCell {
        let cell: CheckmarkCell = tableView.dequeueReusableCell(for: indexPath)
        cell.message = message
        cell.isChecked = isChecked
        cell.editingAccessoryType = cell.accessoryType
        cell.isEditing = false
        return cell
    }

    private func listCell(for tableView: UITableView, at indexPath: IndexPath, field: ListField) -> UITableViewCell {
        switch listRows(for: field)[indexPath.row] {
        case .item(let index):
            return listItemCell(for: tableView, at: indexPath, field: field, index: index)
        case .addConnectedSSID(let ssid):
            let cell: TextCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = tr(format: "tunnelOnDemandAddMessageAddConnectedSSID (%@)", ssid)
            cell.isEditing = true
            return cell
        case .addNew:
            let cell: TextCell = tableView.dequeueReusableCell(for: indexPath)
            switch field {
            case .ssids: cell.message = tr("tunnelOnDemandAddMessageAddNewSSID")
            case .searchDomains: cell.message = tr("tunnelOnDemandRuleAddSearchDomain")
            case .dnsServers: cell.message = tr("tunnelOnDemandRuleAddDNSServer")
            }
            cell.isEditing = true
            return cell
        }
    }

    private func listItemCell(for tableView: UITableView, at indexPath: IndexPath, field: ListField, index: Int) -> UITableViewCell {
        let cell: EditableTextCell = tableView.dequeueReusableCell(for: indexPath)
        let value = items(field)[index]
        cell.message = value
        switch field {
        case .ssids:
            cell.placeholder = tr("tunnelOnDemandSSIDTextFieldPlaceholder")
            cell.valueTextField.keyboardType = .default
        case .searchDomains:
            cell.placeholder = tr("tunnelOnDemandRuleSearchDomainPlaceholder")
            cell.valueTextField.keyboardType = .URL
        case .dnsServers:
            cell.placeholder = tr("tunnelOnDemandRuleDNSServerPlaceholder")
            cell.valueTextField.keyboardType = .numbersAndPunctuation
        }
        cell.valueTextField.textColor = textColor(isValid: isValid(value, in: field))
        cell.isEditing = true
        cell.onValueBeingEdited = { [weak self, weak cell] text in
            guard let self = self, let cell = cell,
                  let indexPath = self.tableView.indexPath(for: cell) else { return }
            var items = self.items(field)
            guard indexPath.row < items.count else { return }
            let oldAddRowCount = self.addRows(for: field).count
            items[indexPath.row] = text
            self.setItems(items, for: field)
            cell.valueTextField.textColor = self.textColor(isValid: self.isValid(text, in: field))
            if self.addRows(for: field).count != oldAddRowCount {
                // The "add connected" row comes and goes as an SSID matches it.
                self.updateConnectedSSIDRow(in: indexPath.section, wasShown: oldAddRowCount > 1)
            }
        }
        return cell
    }

    private func probeCell(for tableView: UITableView, at indexPath: IndexPath) -> UITableViewCell {
        switch probeRows[indexPath.row] {
        case .choice(let choice):
            let message: String
            switch choice {
            case .automatic: message = tr("tunnelOnDemandRuleProbeAutomatic")
            case .none: message = tr("tunnelOnDemandRuleProbeNone")
            case .custom: message = tr("tunnelOnDemandRuleProbeCustom")
            }
            return checkmarkCell(for: tableView, at: indexPath, message: message, isChecked: choice == probeChoice)
        case .url:
            let cell: EditableTextCell = tableView.dequeueReusableCell(for: indexPath)
            cell.message = probeURLText
            cell.placeholder = tr("tunnelOnDemandRuleProbeURLPlaceholder")
            cell.valueTextField.keyboardType = .URL
            cell.valueTextField.textColor = textColor(isValid: OnDemandRule.probeURL(trimmedProbeURLText) != nil)
            cell.isEditing = false
            cell.onValueBeingEdited = { [weak self, weak cell] text in
                guard let self = self else { return }
                self.probeURLText = text
                cell?.valueTextField.textColor = self.textColor(isValid: OnDemandRule.probeURL(self.trimmedProbeURLText) != nil)
            }
            return cell
        }
    }

    private func updateConnectedSSIDRow(in section: Int, wasShown: Bool) {
        let indexPath = IndexPath(row: ssids.count, section: section)
        if wasShown {
            tableView.deleteRows(at: [indexPath], with: .automatic)
        } else {
            tableView.insertRows(at: [indexPath], with: .automatic)
        }
    }
}

// MARK: Editing the lists

extension OnDemandRuleEditTableViewController {
    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        if case .list = sections[indexPath.section] {
            return true
        }
        return false
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        guard case .list(let field) = sections[indexPath.section] else { return .none }
        switch listRows(for: field)[indexPath.row] {
        case .item:
            return .delete
        case .addConnectedSSID, .addNew:
            return .insert
        }
    }

    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        if case .list = sections[indexPath.section] {
            return true
        }
        return false
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        editList(at: indexPath)
    }

    /// Deletes the item, or adds one for an add row.
    private func editList(at indexPath: IndexPath) {
        guard case .list(let field) = sections[indexPath.section] else { return }
        switch listRows(for: field)[indexPath.row] {
        case .item(let index):
            deleteItem(at: index, in: field, section: indexPath.section)
        case .addConnectedSSID(let ssid):
            appendItem(ssid, to: field, section: indexPath.section)
        case .addNew:
            appendItem("", to: field, section: indexPath.section)
        }
    }

    private func appendItem(_ item: String, to field: ListField, section: Int) {
        let oldAddRowCount = addRows(for: field).count
        setItems(items(field) + [item], for: field)
        let newIndexPath = IndexPath(row: items(field).count - 1, section: section)
        let isConnectedSSIDRowRemoved = addRows(for: field).count < oldAddRowCount
        tableView.performBatchUpdates({
            self.tableView.insertRows(at: [newIndexPath], with: .automatic)
            if isConnectedSSIDRowRemoved {
                // Before the update the "add connected" row was where the new item now is.
                self.tableView.deleteRows(at: [newIndexPath], with: .automatic)
            }
        }, completion: nil)
        if item.isEmpty {
            (tableView.cellForRow(at: newIndexPath) as? EditableTextCell)?.beginEditing()
        }
    }

    private func deleteItem(at index: Int, in field: ListField, section: Int) {
        let oldAddRowCount = addRows(for: field).count
        var items = self.items(field)
        items.remove(at: index)
        setItems(items, for: field)

        let oldSections = sections
        loadSections()
        if sections != oldSections {
            // The last SSID is gone from a rule whose interface is not Wi-Fi.
            tableView.deleteSections(IndexSet(integer: section), with: .fade)
            return
        }
        let isConnectedSSIDRowAdded = addRows(for: field).count > oldAddRowCount
        tableView.performBatchUpdates({
            self.tableView.deleteRows(at: [IndexPath(row: index, section: section)], with: .automatic)
            if isConnectedSSIDRowAdded {
                self.tableView.insertRows(at: [IndexPath(row: items.count, section: section)], with: .automatic)
            }
        }, completion: nil)
    }
}

// MARK: UITableViewDelegate

extension OnDemandRuleEditTableViewController {
    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        switch sections[indexPath.section] {
        case .action, .interface:
            return indexPath
        case .list(let field):
            if case .item = listRows(for: field)[indexPath.row] {
                return nil
            }
            return indexPath
        case .probe:
            if case .choice = probeRows[indexPath.row] {
                return indexPath
            }
            return nil
        case .details:
            return nil
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch sections[indexPath.section] {
        case .action:
            didSelectAction(OnDemandRuleEditTableViewController.editableActions[indexPath.row])
        case .interface:
            didSelectInterface(interfaceChoices[indexPath.row])
        case .list:
            // Tapping an add row does what its green button does.
            editList(at: indexPath)
        case .probe:
            if case .choice(let choice) = probeRows[indexPath.row] {
                didSelectProbe(choice)
            }
        case .details:
            break
        }
    }

    private func didSelectAction(_ newAction: OnDemandRule.Action) {
        guard newAction != action else { return }
        action = newAction
        // The probe footer explains the automatic probe, which depends on the action.
        let affected = sections.indices.filter { sections[$0] == .action || sections[$0] == .probe }
        tableView.reloadSections(IndexSet(affected), with: .none)
    }

    private func didSelectInterface(_ choice: InterfaceChoice) {
        guard choice != interfaceChoice else { return }
        switch choice {
        case .any:
            interfaceType = .any
        case .wiFi:
            interfaceType = .wiFi
        case .cellular:
            // NonWiFi, as the simple settings write it, keeps the rule
            // meaningful in the macOS app (where it means Ethernet). A rule
            // that said Cellular keeps saying it.
            interfaceType = originalRule.interfaceType == .cellular ? .cellular : .nonWiFi
        case .ethernet:
            interfaceType = .ethernet
        }

        let oldSections = sections
        loadSections()
        let newSections = sections
        let ssidSection = Section.list(.ssids)
        tableView.performBatchUpdates({
            if let index = newSections.firstIndex(of: .interface) {
                self.tableView.reloadSections(IndexSet(integer: index), with: .none)
            }
            if let index = oldSections.firstIndex(of: ssidSection), !newSections.contains(ssidSection) {
                self.tableView.deleteSections(IndexSet(integer: index), with: .fade)
            } else if let index = newSections.firstIndex(of: ssidSection), !oldSections.contains(ssidSection) {
                self.tableView.insertSections(IndexSet(integer: index), with: .fade)
            } else if let index = newSections.firstIndex(of: ssidSection) {
                // Its footer depends on the interface.
                self.tableView.reloadSections(IndexSet(integer: index), with: .none)
            }
        }, completion: nil)
    }

    private func didSelectProbe(_ choice: ProbeChoice) {
        guard choice != probeChoice else { return }
        probeChoice = choice
        guard let section = sections.firstIndex(of: .probe) else { return }
        tableView.reloadSections(IndexSet(integer: section), with: .automatic)
        if choice == .custom && probeURLText.isEmpty, let row = probeRows.firstIndex(where: { if case .url = $0 { return true } else { return false } }) {
            let indexPath = IndexPath(row: row, section: section)
            DispatchQueue.main.async {
                (self.tableView.cellForRow(at: indexPath) as? EditableTextCell)?.beginEditing()
            }
        }
    }
}
